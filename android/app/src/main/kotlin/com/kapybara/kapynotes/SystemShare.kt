package com.kapybara.kapynotes

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Backs the `kapynotes/system_share` channel: "Other apps…", Android's own
 * chooser for an `ACTION_SEND`, for a note's text or a file. See
 * lib/core/system_share.dart.
 *
 * A file reaches the other app through [ExportFileProvider] with a read grant
 * for that app alone, so it has to be one of the exports in the cache.
 * Android doesn't say whether the person went on to pick an app, so this
 * answers true once the chooser is up.
 */
object SystemShare {
    private const val CHANNEL = "kapynotes/system_share"

    fun register(messenger: BinaryMessenger, activity: () -> Activity): MethodChannel {
        val channel = MethodChannel(messenger, CHANNEL)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "text" -> shareText(call, result, activity())
                "file" -> shareFile(call, result, activity())
                else -> result.notImplemented()
            }
        }
        return channel
    }

    private fun shareText(call: MethodCall, result: MethodChannel.Result, activity: Activity) {
        val text = call.argument<String>("text")
        if (text == null) {
            result.error("arguments", "Nothing to share.", null)
            return
        }
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, text)
            call.argument<String>("subject")?.let { putExtra(Intent.EXTRA_SUBJECT, it) }
        }
        choose(send, result, activity)
    }

    private fun shareFile(call: MethodCall, result: MethodChannel.Result, activity: Activity) {
        val file = call.argument<String>("path")?.let { File(it) }
        if (file == null || !file.exists()) {
            result.error("missing", "That file is no longer there.", null)
            return
        }
        val uri = ExportFileProvider.uriFor(activity, file)
        if (uri == null) {
            result.error("not-shareable", "That file can't be shared.", null)
            return
        }
        val name = call.argument<String>("suggestedName") ?: file.name
        val send = Intent(Intent.ACTION_SEND).apply {
            type = call.argument<String>("mimeType") ?: "application/octet-stream"
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData.newRawUri(name, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        choose(send, result, activity)
    }

    private fun choose(send: Intent, result: MethodChannel.Result, activity: Activity) {
        try {
            activity.startActivity(Intent.createChooser(send, null))
            result.success(true)
        } catch (error: Exception) {
            // No app to send to, or a text too large for an intent to carry.
            result.error("no-share-sheet", "This device can't share that.", null)
        }
    }
}
