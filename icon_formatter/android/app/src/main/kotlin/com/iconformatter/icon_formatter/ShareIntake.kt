package com.iconformatter.icon_formatter

import android.content.Context
import android.net.Uri
import android.webkit.MimeTypeMap
import java.io.File

/** Copies images received from the Android share sheet into the app cache. */
object ShareIntake {
    const val MAX_FILES = 50
    private const val DIR = "shared"
    private const val KEEP_MS = 60 * 60 * 1000L

    /** Largest .nip project accepted; the Dart side checks the same cap. */
    const val MAX_PROJECT_BYTES = 200L * 1024 * 1024

    /**
     * Copies one opened file (a .nip project) into cacheDir/shared under the given
     * extension. Null when it is unreadable or over [MAX_PROJECT_BYTES]. Call off the UI thread.
     */
    fun copyFileToCache(c: Context, uri: Uri, ext: String): String? {
        val dir = File(c.cacheDir, DIR).apply { mkdirs() }
        val f = File(dir, "opened_${System.currentTimeMillis()}.$ext")
        val ok = try {
            var total = 0L
            val input = c.contentResolver.openInputStream(uri) ?: return null
            input.use { inp ->
                f.outputStream().use { out ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = inp.read(buf)
                        if (n < 0) break
                        total += n
                        if (total > MAX_PROJECT_BYTES) break
                        out.write(buf, 0, n)
                    }
                }
            }
            total in 1..MAX_PROJECT_BYTES
        } catch (_: Exception) {
            false
        }
        if (!ok) {
            f.delete()
            return null
        }
        return f.absolutePath
    }

    /** Streams each URI into cacheDir/shared and returns the file paths. Call off the UI thread. */
    fun copyToCache(c: Context, uris: List<Uri>): List<String> {
        if (uris.isEmpty()) return emptyList()
        val dir = File(c.cacheDir, DIR).apply { mkdirs() }
        // files of an earlier share, already read by Dart
        val old = System.currentTimeMillis() - KEEP_MS
        dir.listFiles()?.forEach { if (it.lastModified() < old) it.delete() }
        val stamp = System.currentTimeMillis()
        val out = ArrayList<String>()
        uris.forEachIndexed { i, uri ->
            try {
                val type = c.contentResolver.getType(uri)
                val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(type) ?: "png"
                val f = File(dir, "shared_${stamp}_$i.$ext")
                val copied = c.contentResolver.openInputStream(uri)?.use { input ->
                    f.outputStream().use { input.copyTo(it) }
                }
                if (copied != null && f.length() > 0) out.add(f.absolutePath) else f.delete()
            } catch (_: Exception) {
                // unreadable item: skipped
            }
        }
        return out
    }
}
