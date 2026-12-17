package com.sarthirakshak.app.engine

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.util.Log
import org.vosk.Recognizer

/**
 * Reads the microphone and gives the sound to the offline recognizer. Our own loop instead of Vosk's
 * SpeechService, because Android does not report it when another app (a call) or a background start
 * takes the microphone away: the recording goes on, but with pure silence. [silent] sees that, so the
 * user is told when Voice SOS cannot hear.
 */
class VoiceMic(
    private val recognizer: Recognizer,
    private val onText: (json: String?, endOfUtterance: Boolean) -> Unit,
    private val onError: (Exception) -> Unit,
) {
    @Volatile private var running = true
    private val silence = SilenceWatch()
    private val record: AudioRecord
    private val thread: Thread

    /** True while the microphone gives nothing at all. */
    val silent get() = silence.silent

    init {
        record = open()
        thread = Thread({ loop() }, "voice-sos").apply { start() }
    }

    @SuppressLint("MissingPermission") // checked by VoiceSos.listen
    private fun open(): AudioRecord {
        val min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val r = AudioRecord(
            MediaRecorder.AudioSource.VOICE_RECOGNITION, RATE, AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT, maxOf(min, BLOCK * 4),
        )
        try {
            check(r.state == AudioRecord.STATE_INITIALIZED) { "Microphone not ready" }
            r.startRecording()
            check(r.recordingState == AudioRecord.RECORDSTATE_RECORDING) { "Microphone is used by another app" }
        } catch (e: Exception) {
            r.release()
            throw e
        }
        return r
    }

    private fun loop() {
        val block = ShortArray(BLOCK)
        try {
            while (running) {
                val n = record.read(block, 0, block.size)
                if (n < 0) throw IllegalStateException("Microphone stopped ($n)")
                if (n == 0 || !running) continue
                silence.onBlock(block, n, System.currentTimeMillis())
                if (recognizer.acceptWaveForm(block, n)) onText(recognizer.result, true) else onText(recognizer.partialResult, false)
            }
        } catch (e: Exception) {
            if (running) onError(e)
        } finally {
            try { record.stop() } catch (e: Exception) { /* already stopped */ }
            record.release()
            recognizer.close()
        }
    }

    /** Stops and waits a moment, so the microphone is free for the SOS recorder. */
    fun stop() {
        running = false
        if (Thread.currentThread() !== thread) {
            try { thread.join(1_000) } catch (e: InterruptedException) { Log.w("SafetyEngine", "Voice stop interrupted") }
        }
    }

    private companion object {
        const val RATE = 16_000
        const val BLOCK = RATE / 5 // 0.2 s
    }
}

/** A real microphone always has a little noise: only zeros for [SILENT_MS] means it was taken away. */
class SilenceWatch {
    private var zerosSince = 0L

    @Volatile var silent = false
        private set

    fun onBlock(samples: ShortArray, count: Int, now: Long) {
        for (i in 0 until count) {
            if (samples[i] != 0.toShort()) {
                zerosSince = 0L
                silent = false
                return
            }
        }
        if (zerosSince == 0L) zerosSince = now
        if (now - zerosSince >= SILENT_MS) silent = true
    }

    companion object {
        const val SILENT_MS = 10_000L
    }
}
