package com.sarthirakshak.app.engine

import android.content.Context
import org.json.JSONObject
import java.io.File

/**
 * Audio clips kept on this phone (encrypted, key in the Keystore) so the user can listen to them in
 * the app, also when the upload failed. Each account has its own folder: `clips/<account>/<id>.enc`
 * with `<id>.json` beside it. Nobody else who logs in on this phone sees them, and they are still
 * there when the same person logs in again. Deleted after [KEEP_DAYS] like on the server, or with
 * the account.
 */
class LocalClips(private val root: File) {
    constructor(context: Context) : this(File(context.filesDir, "clips"))

    /** The folder for new recordings of this account. */
    fun dir(owner: String?) = File(root, folder(owner)).apply { mkdirs() }

    private fun folder(owner: String?) = owner?.takeIf { it.isNotBlank() } ?: NO_OWNER

    /** One recording of this account (it may not exist). */
    fun file(owner: String?, id: String) = File(File(root, folder(owner)), "$id.enc")

    /** The details go beside the recording itself. */
    fun save(clip: File, sosId: String, recordedAt: Long, seconds: Int) {
        meta(clip).writeText(
            JSONObject()
                .put("id", clip.nameWithoutExtension)
                .put("sosId", sosId)
                .put("recordedAt", recordedAt)
                .put("seconds", seconds)
                .put("uploaded", false)
                .toString(),
        )
    }

    fun setUploaded(clip: File, uploaded: Boolean) {
        val m = meta(clip)
        if (!m.exists()) return
        try {
            m.writeText(JSONObject(m.readText()).put("uploaded", uploaded).toString())
        } catch (e: Exception) {
            // keep the old state
        }
    }

    /** Newest first; only this account's clips, and only those whose file is still there. */
    fun list(owner: String?, sosId: String? = null): List<JSONObject> =
        read(File(root, folder(owner)))
            .map { it.second }
            .filter { sosId == null || it.optString("sosId") == sosId }
            .sortedByDescending { it.optLong("recordedAt") }

    /**
     * Before 1.1.20 all clips were directly in `clips/` and belonged to whoever was logged in.
     * They move to that account's folder, so nothing is lost with the update.
     */
    fun adopt(owner: String) {
        val old = root.listFiles { f -> f.isFile } ?: return
        if (old.isEmpty()) return
        val to = dir(owner)
        for (f in old) f.renameTo(File(to, f.name))
    }

    /** Where a clip is now: the upload list may still hold the place it had before [adopt]. */
    fun locate(path: String): File {
        val f = File(path)
        if (f.exists()) return f
        return accounts().map { File(it, f.name) }.firstOrNull { it.exists() } ?: f
    }

    /** Deletes what is older than [KEEP_DAYS], of every account on this phone. */
    fun cleanup(now: Long = System.currentTimeMillis()) {
        val cutoff = now - KEEP_DAYS * 24L * 3600_000L
        for (folder in accounts() + root) {
            for ((clip, m) in read(folder)) {
                if (m.optLong("recordedAt") < cutoff) {
                    clip.delete()
                    meta(clip).delete()
                }
            }
        }
    }

    /** "Delete my account": this account's recordings go too. */
    fun deleteAll(owner: String?) {
        File(root, folder(owner)).deleteRecursively()
    }

    private fun accounts(): List<File> = (root.listFiles { f -> f.isDirectory } ?: emptyArray()).toList()

    private fun read(folder: File): List<Pair<File, JSONObject>> =
        (folder.listFiles { f -> f.isFile && f.name.endsWith(".json") } ?: emptyArray()).mapNotNull { f ->
            val clip = File(folder, "${f.nameWithoutExtension}.enc")
            if (!clip.exists()) return@mapNotNull null
            try { clip to JSONObject(f.readText()) } catch (e: Exception) { null }
        }

    private fun meta(clip: File) = File(clip.parentFile, "${clip.nameWithoutExtension}.json")

    companion object {
        const val KEEP_DAYS = 30
        private const val NO_OWNER = "none"
    }
}
