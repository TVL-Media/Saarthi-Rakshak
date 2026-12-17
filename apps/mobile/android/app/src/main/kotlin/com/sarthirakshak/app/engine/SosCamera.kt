package com.sarthirakshak.app.engine

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.TotalCaptureResult
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.util.Size
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Takes one back and one front photo without any screen, so SOS photos also work with the phone
 * locked or the app in the background. Android allows this only while the safety service holds the
 * camera type, which it can get only if the SOS started (or the app was opened) on screen.
 */
class SosCamera(private val context: Context) {
    private val manager = context.getSystemService(CameraManager::class.java)

    fun allowed() = context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

    /** Runs on its own thread; both callbacks are called there. */
    fun takePair(onPhoto: (camera: String, jpeg: ByteArray) -> Unit, onDone: () -> Unit) {
        Thread({
            val thread = HandlerThread("sos-camera-callbacks").apply { start() }
            try {
                for ((name, facing) in listOf("back" to CameraCharacteristics.LENS_FACING_BACK, "front" to CameraCharacteristics.LENS_FACING_FRONT)) {
                    try {
                        val id = manager.cameraIdList.firstOrNull {
                            manager.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) == facing
                        } ?: continue
                        onPhoto(name, capture(id, Handler(thread.looper)))
                    } catch (e: Exception) {
                        // Busy in another app, or not allowed from the background: tried again later.
                        Log.w(TAG, "No $name photo", e)
                    }
                }
            } finally {
                thread.quitSafely()
                onDone()
            }
        }, "sos-camera").start()
    }

    @SuppressLint("MissingPermission")
    private fun capture(id: String, handler: Handler): ByteArray {
        val info = manager.getCameraCharacteristics(id)
        val sizes = info.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)!!
        val jpegSize = pick(sizes.getOutputSizes(ImageFormat.JPEG), 1280)
        val previewSize = pick(sizes.getOutputSizes(ImageFormat.YUV_420_888), 640)

        var device: CameraDevice? = null
        var session: CameraCaptureSession? = null
        val jpeg = ImageReader.newInstance(jpegSize.width, jpegSize.height, ImageFormat.JPEG, 2)
        // Never shown or kept: the camera needs a moment of preview to set the brightness and focus.
        val preview = ImageReader.newInstance(previewSize.width, previewSize.height, ImageFormat.YUV_420_888, 3)
        try {
            preview.setOnImageAvailableListener({ r -> r.acquireLatestImage()?.close() }, handler)
            val photo = CompletableFuture<ByteArray>()
            jpeg.setOnImageAvailableListener({ r ->
                r.acquireNextImage()?.use { image ->
                    val buffer = image.planes[0].buffer
                    photo.complete(ByteArray(buffer.remaining()).also { buffer.get(it) })
                }
            }, handler)

            device = open(id, handler)
            session = configure(device, listOf(preview.surface, jpeg.surface), handler)

            val ready = CountDownLatch(1)
            val warmUp = device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                addTarget(preview.surface)
                set(CaptureRequest.CONTROL_AF_MODE, focusMode(info))
            }
            session.setRepeatingRequest(warmUp.build(), object : CameraCaptureSession.CaptureCallback() {
                private var frames = 0
                override fun onCaptureCompleted(s: CameraCaptureSession, r: CaptureRequest, result: TotalCaptureResult) {
                    val ae = result.get(CaptureResult.CONTROL_AE_STATE)
                    if (++frames >= 10 && (ae == null || ae == CaptureResult.CONTROL_AE_STATE_CONVERGED || ae == CaptureResult.CONTROL_AE_STATE_FLASH_REQUIRED)) {
                        ready.countDown()
                    }
                }
            }, handler)
            ready.await(2, TimeUnit.SECONDS) // in the dark it may never settle: take it anyway

            val still = device.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE).apply {
                addTarget(jpeg.surface)
                set(CaptureRequest.CONTROL_AF_MODE, focusMode(info))
                set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON) // never the flash
                set(CaptureRequest.JPEG_QUALITY, 80.toByte())
                set(CaptureRequest.JPEG_ORIENTATION, info.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0)
            }
            session.capture(still.build(), null, handler)
            return photo.get(6, TimeUnit.SECONDS)
        } finally {
            try { session?.close() } catch (e: Exception) { Log.w(TAG, "close session", e) }
            try { device?.close() } catch (e: Exception) { Log.w(TAG, "close camera", e) }
            jpeg.close()
            preview.close()
        }
    }

    @SuppressLint("MissingPermission")
    private fun open(id: String, handler: Handler): CameraDevice {
        val opened = CompletableFuture<CameraDevice>()
        manager.openCamera(id, object : CameraDevice.StateCallback() {
            override fun onOpened(d: CameraDevice) {
                if (!opened.complete(d)) d.close() // too late: nobody waits for it any more
            }
            override fun onDisconnected(d: CameraDevice) {
                opened.completeExceptionally(IllegalStateException("Camera disconnected"))
                d.close()
            }
            override fun onError(d: CameraDevice, error: Int) {
                opened.completeExceptionally(IllegalStateException("Camera error $error"))
                d.close()
            }
        }, handler)
        try {
            return opened.get(5, TimeUnit.SECONDS)
        } catch (e: Exception) {
            opened.cancel(true)
            throw e
        }
    }

    private fun configure(device: CameraDevice, surfaces: List<android.view.Surface>, handler: Handler): CameraCaptureSession {
        val configured = CompletableFuture<CameraCaptureSession>()
        @Suppress("DEPRECATION") // the replacement needs Android 9
        device.createCaptureSession(surfaces, object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(s: CameraCaptureSession) { configured.complete(s) }
            override fun onConfigureFailed(s: CameraCaptureSession) {
                configured.completeExceptionally(IllegalStateException("Camera setup failed"))
            }
        }, handler)
        return configured.get(5, TimeUnit.SECONDS)
    }

    private fun focusMode(info: CameraCharacteristics): Int {
        val modes = info.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES) ?: IntArray(0)
        return if (CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE in modes) CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE
        else CaptureRequest.CONTROL_AF_MODE_OFF
    }

    /** The largest size whose long side is at most [max] (the smallest one if all are larger). */
    private fun pick(sizes: Array<Size>, max: Int): Size =
        sizes.filter { maxOf(it.width, it.height) <= max }.maxByOrNull { it.width * it.height }
            ?: sizes.minBy { it.width * it.height }

    private companion object {
        const val TAG = "SarthiCamera"
    }
}
