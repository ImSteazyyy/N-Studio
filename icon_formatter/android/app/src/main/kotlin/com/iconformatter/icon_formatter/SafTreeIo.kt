package com.iconformatter.icon_formatter

import android.content.Context
import android.net.Uri
import androidx.documentfile.provider.DocumentFile
import java.io.File

/**
 * Storage Access Framework (DocumentFile) directory copy helpers extracted from
 * [MainActivity] with identical naming, MIME mapping and I/O semantics.
 */
object SafTreeIo {
    private fun uniqueName(dir: DocumentFile, name: String): String {
        if (dir.findFile(name) == null) return name
        val dot = name.lastIndexOf('.')
        val stem = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var i = 1
        while (dir.findFile("$stem ($i)$ext") != null) i++
        return "$stem ($i)$ext"
    }

    private fun mime(name: String): String = when (name.substringAfterLast('.', "").lowercase()) {
        "png" -> "image/png"
        "xml" -> "text/xml"
        "json" -> "application/json"
        "zip" -> "application/zip"
        "txt" -> "text/plain"
        else -> "application/octet-stream"
    }

    fun writeDirToTree(context: Context, treeUri: String, srcDir: String, subfolder: String?): Int {
        val root = DocumentFile.fromTreeUri(context, Uri.parse(treeUri))
            ?: throw IllegalStateException("invalid folder")
        var target = root
        if (!subfolder.isNullOrEmpty()) {
            target = root.createDirectory(uniqueName(root, subfolder))
                ?: throw IllegalStateException("cannot create folder")
        }
        return copyDir(context, File(srcDir), target)
    }

    private fun copyDir(context: Context, src: File, dst: DocumentFile): Int {
        var n = 0
        val children = src.listFiles()?.sortedBy { it.name } ?: return 0
        for (f in children) {
            if (f.isDirectory) {
                val sub = dst.findFile(f.name)?.takeIf { it.isDirectory }
                    ?: dst.createDirectory(f.name) ?: continue
                n += copyDir(context, f, sub)
            } else {
                val name = uniqueName(dst, f.name)
                val doc = dst.createFile(mime(f.name), name) ?: continue
                context.contentResolver.openOutputStream(doc.uri)?.use { out ->
                    f.inputStream().use { it.copyTo(out) }
                }
                n++
            }
        }
        return n
    }

    fun copyTreeToDir(context: Context, treeUri: String, destDir: String): Int {
        val root = DocumentFile.fromTreeUri(context, Uri.parse(treeUri))
            ?: throw IllegalStateException("invalid folder")
        val dest = File(destDir)
        dest.mkdirs()
        return copyTree(context, root, dest)
    }

    private fun copyTree(context: Context, src: DocumentFile, dest: File): Int {
        var n = 0
        for (f in src.listFiles()) {
            val name = f.name ?: continue
            if (f.isDirectory) {
                n += copyTree(context, f, File(dest, name).apply { mkdirs() })
            } else {
                context.contentResolver.openInputStream(f.uri)?.use { inp ->
                    File(dest, name).outputStream().use { inp.copyTo(it) }
                }
                n++
            }
        }
        return n
    }
}
