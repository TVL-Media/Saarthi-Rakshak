package com.sarthirakshak.app.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/** "Old recordings are being lost": they stay with the account, 30 days. */
class LocalClipsTest {
    @get:Rule val tmp = TemporaryFolder()

    private val day = 24L * 3600_000L
    private val now = 1_000L * day
    private val root by lazy { File(tmp.root, "clips") }
    private val clips by lazy { LocalClips(root) }

    private fun record(folder: File, id: String, at: Long, sosId: String = "s1"): File {
        folder.mkdirs()
        val f = File(folder, "$id.enc").apply { writeText("sound") }
        clips.save(f, sosId, at, 30)
        return f
    }

    private fun ids(owner: String?) = clips.list(owner).map { it.getString("id") }

    @Test fun `each account sees only its own recordings, also after somebody else logged in`() {
        record(clips.dir("asha"), "a1", now - 3 * day)
        record(clips.dir("asha"), "a2", now)
        record(clips.dir("ravi"), "r1", now)
        assertEquals(listOf("a2", "a1"), ids("asha"))
        assertEquals(listOf("r1"), ids("ravi"))
        assertEquals(emptyList<String>(), ids(null))
        assertFalse(clips.file("ravi", "a1").exists())
        assertTrue(clips.file("asha", "a1").exists())
    }

    @Test fun `recordings from the old version move to the account and can still be sent`() {
        val old = record(root, "o1", now - 2 * day)
        clips.adopt("asha")
        assertEquals(listOf("o1"), ids("asha"))
        val found = clips.locate(old.path)
        assertTrue(found.exists())
        clips.setUploaded(found, true)
        assertTrue(clips.list("asha").single().getBoolean("uploaded"))
        clips.adopt("ravi")
        assertEquals(emptyList<String>(), ids("ravi"))
    }

    @Test fun `deleted after 30 days, for every account`() {
        record(clips.dir("asha"), "new", now - 29 * day)
        record(clips.dir("asha"), "old", now - 31 * day)
        record(clips.dir("ravi"), "old2", now - 31 * day)
        clips.cleanup(now)
        assertEquals(listOf("new"), ids("asha"))
        assertFalse(clips.file("asha", "old").exists())
        assertFalse(clips.file("ravi", "old2").exists())
    }

    @Test fun `deleting the account deletes only its recordings`() {
        record(clips.dir("asha"), "a1", now)
        record(clips.dir("ravi"), "r1", now)
        clips.deleteAll("asha")
        assertEquals(emptyList<String>(), ids("asha"))
        assertEquals(listOf("r1"), ids("ravi"))
    }
}
