package com.sarthirakshak.app.engine

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Voice SOS must know when Android gives it only silence (a call, or refused in the background). */
class SilenceWatchTest {
    private val zeros = ShortArray(3200)
    private val quietRoom = ShortArray(3200).also { it[1500] = 2 }

    @Test fun `only zeros for 10 seconds means the microphone was taken away`() {
        val w = SilenceWatch()
        for (t in 0L until 10_000L step 200L) w.onBlock(zeros, zeros.size, 1_000 + t)
        assertFalse(w.silent)
        w.onBlock(zeros, zeros.size, 11_000)
        assertTrue(w.silent)
    }

    @Test fun `a quiet room is not silence, and sound ends it at once`() {
        val w = SilenceWatch()
        for (t in 0L..60_000L step 200L) w.onBlock(quietRoom, quietRoom.size, 1_000 + t)
        assertFalse(w.silent)
        for (t in 0L..20_000L step 200L) w.onBlock(zeros, zeros.size, 100_000 + t)
        assertTrue(w.silent)
        w.onBlock(quietRoom, quietRoom.size, 121_000)
        assertFalse(w.silent)
    }
}
