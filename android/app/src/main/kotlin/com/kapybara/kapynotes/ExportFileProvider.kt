package com.kapybara.kapynotes

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.File
import java.io.FileNotFoundException

/**
 * Read-only access to the one note export waiting in the cache, for the app a
 * person picks in the share sheet. Only files directly inside `cache/export`
 * can be named, and only with the read grant the share intent carries.
 */
class ExportFileProvider : ContentProvider() {
    companion object {
        private const val DIRECTORY = "export"

        private fun authority(context: Context) = "${context.packageName}.export"

        private fun directory(context: Context) = File(context.cacheDir, DIRECTORY)

        /** The address another app reads [file] at, or null if it isn't an export. */
        fun uriFor(context: Context, file: File): Uri? {
            val inside = file.canonicalFile.parentFile == directory(context).canonicalFile
            if (!inside) return null
            return Uri.Builder()
                .scheme("content")
                .authority(authority(context))
                .appendPath(file.name)
                .build()
        }

        private fun mimeFor(name: String): String = when (name.substringAfterLast('.', "").lowercase()) {
            "pdf" -> "application/pdf"
            "docx" -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
            "md" -> "text/markdown"
            "txt" -> "text/plain"
            "zip" -> "application/zip"
            "png" -> "image/png"
            else -> "application/octet-stream"
        }
    }

    override fun onCreate(): Boolean = true

    private fun fileFor(uri: Uri): File {
        val context = context ?: throw FileNotFoundException("No context")
        val name = uri.pathSegments.singleOrNull() ?: throw FileNotFoundException("Not an export")
        val directory = directory(context).canonicalFile
        val file = File(directory, name).canonicalFile
        if (file.parentFile != directory || !file.isFile) {
            throw FileNotFoundException("The export is gone")
        }
        return file
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException("Exports are read-only")
        return ParcelFileDescriptor.open(fileFor(uri), ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun getType(uri: Uri): String = mimeFor(uri.lastPathSegment ?: "")

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor {
        val file = fileFor(uri)
        val columns = projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        val row = columns.map { column ->
            when (column) {
                OpenableColumns.DISPLAY_NAME -> file.name
                OpenableColumns.SIZE -> file.length()
                else -> null
            }
        }
        return MatrixCursor(columns, 1).apply { addRow(row) }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
}
