package com.kapybara.kapynotes

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.OpenableColumns
import android.util.Log
import android.webkit.MimeTypeMap
import androidx.core.content.IntentCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors
import org.json.JSONArray
import org.json.JSONObject

/**
 * Photos, videos and audio shared from another app, copied into the app's
 * own storage for Dart to take (lib/core/share_inbox.dart).
 *
 * A share's read grant lasts only as long as the activity it was given to,
 * so the files are copied as soon as [MainActivity] has it, on a thread of
 * their own, a few kilobytes at a time: a video is never held in memory
 * whole. Each share is copied into `no_backup/share_inbox/.tmp-<id>`, then
 * renamed to `<id>` once its `share.json` is written, so Dart never sees one
 * half copied. Its id is marked under `.seen` before anything is copied, so
 * an intent Android delivers again (a restore, a return from Recents) never
 * copies it twice. Nothing is sent anywhere.
 */
object ShareInbox {
    private const val TAG = "KapyNotes"
    private const val CHANNEL = "kapynotes/share"
    private const val FOLDER = "share_inbox"
    private const val SEEN = ".seen"
    private const val MANIFEST = "share.json"

    /** MainActivity's action for a share passed on by [ShareActivity]. */
    const val ACTION_SHARED = "com.kapybara.kapynotes.SHARED"
    private const val EXTRA_ID = "com.kapybara.kapynotes.SHARE_ID"
    private const val EXTRA_URIS = "com.kapybara.kapynotes.SHARE_URIS"
    private const val EXTRA_TYPE = "com.kapybara.kapynotes.SHARE_TYPE"
    private const val EXTRA_UNREAD = "com.kapybara.kapynotes.SHARE_UNREAD"

    /** The kinds of file taken from other apps, by the first half of their type. */
    private val KINDS = setOf("image", "video", "audio")

    /** KapyAttachment.perQuestion: the most files one question takes. */
    private const val PER_QUESTION = 8

    /**
     * proAttachmentMaxBytes less fileSealingOverhead: a file bigger than this
     * can't be attached on any plan, so it isn't copied. Dart refuses the
     * ones too big for the person's own plan, as the paperclip does.
     */
    private const val MAX_BYTES = 100L * 1024 * 1024 - 41

    /** How long a share's id is remembered, as Dart keeps a share. */
    private const val SEEN_FOR_MS = 7L * 24 * 60 * 60 * 1000

    private val copier = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null

    fun register(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        channel =
            MethodChannel(messenger, CHANNEL).apply {
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "inbox" -> result.success(folder(app).absolutePath)
                        else -> result.notImplemented()
                    }
                }
            }
    }

    fun unregister() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    /** Under no_backup, so a share waiting here never goes into a backup. */
    private fun folder(context: Context) = File(context.noBackupFilesDir, FOLDER)

    /**
     * The intent that passes [shared] on to [MainActivity], with its read
     * grant, or null when it shares nothing this app takes. Only content
     * from another app is taken: never a `file:` path, which could name the
     * app's own private files, and never one of the app's own providers.
     */
    fun forward(context: Context, shared: Intent?): Intent? {
        if (shared == null) return null
        val all =
            when (shared.action) {
                Intent.ACTION_SEND ->
                    listOfNotNull(
                        IntentCompat.getParcelableExtra(shared, Intent.EXTRA_STREAM, Uri::class.java),
                    )
                Intent.ACTION_SEND_MULTIPLE ->
                    IntentCompat.getParcelableArrayListExtra(
                        shared,
                        Intent.EXTRA_STREAM,
                        Uri::class.java,
                    ) ?: emptyList()
                else -> return null
            }.ifEmpty { clipUris(shared) }.distinct()
        // A share with nothing in it still opens an empty share, so the app
        // can say it couldn't add it rather than open as if nothing came.
        val (readable, unreadable) = all.partition { isOthers(context, it) && mayRead(context, it) }
        val clip = readable.firstOrNull()?.let { ClipData.newRawUri(null, it) }
        for (uri in readable.drop(1)) clip?.addItem(ClipData.Item(uri))
        return Intent(context, MainActivity::class.java).apply {
            action = ACTION_SHARED
            putExtra(EXTRA_ID, UUID.randomUUID().toString())
            putParcelableArrayListExtra(EXTRA_URIS, ArrayList(readable))
            putExtra(EXTRA_UNREAD, unreadable.size)
            putExtra(EXTRA_TYPE, shared.type)
            clip?.let { clipData = it }
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        }
    }

    /**
     * Whether the share gave this app [uri] to read. One it didn't can't be
     * passed on (Android refuses the whole intent), so it is counted as a
     * file that couldn't be read.
     */
    private fun mayRead(context: Context, uri: Uri): Boolean =
        context.checkUriPermission(
            uri,
            Process.myPid(),
            Process.myUid(),
            Intent.FLAG_GRANT_READ_URI_PERMISSION,
        ) == PackageManager.PERMISSION_GRANTED

    private fun clipUris(intent: Intent): List<Uri> {
        val clip = intent.clipData ?: return emptyList()
        return (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
    }

    private fun isOthers(context: Context, uri: Uri): Boolean {
        if (uri.scheme != "content") return false
        val authority = uri.authority ?: return false
        val own = context.packageName
        return authority != own && !authority.startsWith("$own.")
    }

    /**
     * Copies the share [intent] carries, if it carries one, and takes it off
     * the intent so that nothing asks for it again.
     */
    fun receive(context: Context, intent: Intent?) {
        if (intent?.action != ACTION_SHARED) return
        intent.action = null
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val id = intent.getStringExtra(EXTRA_ID) ?: return
        if (!id.matches(Regex("[0-9a-f-]{36}"))) return
        val listed =
            IntentCompat.getParcelableArrayListExtra(intent, EXTRA_URIS, Uri::class.java)
                ?: return
        // MainActivity is exported, so any app can send this action: what it
        // names is held to the same rule as a share [forward] passed on.
        val uris = listed.filter { isOthers(context, it) }
        val type = intent.getStringExtra(EXTRA_TYPE)
        val unread =
            intent.getIntExtra(EXTRA_UNREAD, 0).coerceAtLeast(0) + (listed.size - uris.size)
        val app = context.applicationContext
        copier.execute {
            val copied =
                try {
                    copy(app, id, uris, type, unread)
                } catch (error: Exception) {
                    Log.w(TAG, "A share could not be copied: ${error.javaClass.simpleName}")
                    false
                }
            if (copied) main.post { channel?.invokeMethod("arrived", null) }
        }
    }

    private fun copy(
        context: Context,
        id: String,
        uris: List<Uri>,
        type: String?,
        unreadBefore: Int,
    ): Boolean {
        val inbox = folder(context)
        val seen = File(inbox, SEEN)
        if (!seen.isDirectory && !seen.mkdirs()) return false
        forgetOld(seen)
        if (!File(seen, id).createNewFile()) return false
        val tmp = File(inbox, ".tmp-$id")
        if (!tmp.mkdirs()) return false
        val files = JSONArray()
        val tooBig = JSONArray()
        var over = 0
        var unread = unreadBefore
        for (uri in uris) {
            val mime = typeOf(context, uri, type)
            if (mime == null || mime.substringBefore('/') !in KINDS) {
                unread++
                continue
            }
            if (files.length() >= PER_QUESTION) {
                over++
                continue
            }
            val (name, size) = describe(context, uri, mime, files.length())
            if (size != null && size > MAX_BYTES) {
                tooBig.put(name)
                continue
            }
            val file = unique(tmp, safe(name))
            when (stream(context, uri, file)) {
                Copied.WHOLE ->
                    files.put(
                        JSONObject()
                            .put("file", file.name)
                            .put("mime", mime)
                            .put("bytes", file.length()),
                    )
                Copied.TOO_BIG -> tooBig.put(name)
                Copied.FAILED -> unread++
            }
        }
        val share =
            JSONObject()
                .put("version", 1)
                .put("files", files)
                .put("over", over)
                .put("unread", unread)
                .put("tooBig", tooBig)
        File(tmp, MANIFEST).writeText(share.toString())
        if (!tmp.renameTo(File(inbox, id))) {
            tmp.deleteRecursively()
            return false
        }
        return true
    }

    private enum class Copied { WHOLE, TOO_BIG, FAILED }

    /** Copies [uri] into [file], 64 KB at a time, stopping past [MAX_BYTES]. */
    private fun stream(context: Context, uri: Uri, file: File): Copied {
        try {
            val input = context.contentResolver.openInputStream(uri) ?: return Copied.FAILED
            input.use { from ->
                file.outputStream().use { to ->
                    val buffer = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        val read = from.read(buffer)
                        if (read < 0) break
                        total += read
                        if (total > MAX_BYTES) {
                            to.close()
                            file.delete()
                            return Copied.TOO_BIG
                        }
                        to.write(buffer, 0, read)
                    }
                }
            }
            if (file.length() == 0L) {
                file.delete()
                return Copied.FAILED
            }
            return Copied.WHOLE
        } catch (error: IOException) {
            Log.w(TAG, "A shared file could not be read: ${error.javaClass.simpleName}")
        } catch (error: SecurityException) {
            Log.w(TAG, "A shared file could not be read: ${error.javaClass.simpleName}")
        }
        file.delete()
        return Copied.FAILED
    }

    /**
     * What [uri] is, by what its provider says, else by the type the share
     * named when that names one kind exactly, else by its name.
     */
    private fun typeOf(context: Context, uri: Uri, shared: String?): String? {
        val provided = try {
            context.contentResolver.getType(uri)
        } catch (error: SecurityException) {
            null
        }
        if (provided != null && !provided.endsWith("/*")) return provided.lowercase()
        if (shared != null && !shared.contains('*')) return shared.lowercase()
        val extension = MimeTypeMap.getFileExtensionFromUrl(uri.toString())
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension.lowercase())
            ?: provided?.lowercase()
    }

    /** The name [uri] goes by, or one made up for it, and its size if known. */
    private fun describe(context: Context, uri: Uri, mime: String, index: Int): Pair<String, Long?> {
        var name: String? = null
        var size: Long? = null
        try {
            context.contentResolver
                .query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val nameAt = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        val sizeAt = cursor.getColumnIndex(OpenableColumns.SIZE)
                        if (nameAt >= 0 && !cursor.isNull(nameAt)) name = cursor.getString(nameAt)
                        if (sizeAt >= 0 && !cursor.isNull(sizeAt)) size = cursor.getLong(sizeAt)
                    }
                }
        } catch (error: Exception) {
            Log.w(TAG, "A shared file has no name: ${error.javaClass.simpleName}")
        }
        val shown = name?.substringAfterLast('/')?.trim()?.takeIf { it.isNotEmpty() }
        if (shown != null) return shown to size
        val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
        val kind =
            when (mime.substringBefore('/')) {
                "image" -> "Photo"
                "video" -> "Video"
                else -> "Recording"
            }
        val made = if (extension == null) "$kind ${index + 1}" else "$kind ${index + 1}.$extension"
        return made to size
    }

    /** [name] as a file name in the share's folder: no path, no leading dot. */
    private fun safe(name: String): String {
        val plain = name.replace(Regex("[\\\\/:\\u0000-\\u001f]"), "_").trimStart('.').take(100)
        return plain.ifEmpty { "file" }
    }

    /**
     * [name] in [folder], or "name (2)" and on when a file shared before it
     * had the same name. Dart reads a file's name from its path, so each one
     * keeps the name it had in the other app.
     */
    private fun unique(folder: File, name: String): File {
        var file = File(folder, name)
        val base = name.substringBeforeLast('.')
        val extension = name.substringAfterLast('.', "")
        var n = 2
        while (file.exists() || file.name == MANIFEST) {
            file = File(folder, if (extension.isEmpty()) "$base ($n)" else "$base ($n).$extension")
            n++
        }
        return file
    }

    private fun forgetOld(seen: File) {
        val before = System.currentTimeMillis() - SEEN_FOR_MS
        seen.listFiles()?.forEach { if (it.lastModified() < before) it.delete() }
    }
}
