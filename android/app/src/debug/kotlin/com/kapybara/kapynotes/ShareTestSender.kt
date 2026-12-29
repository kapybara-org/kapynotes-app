package com.kapybara.kapynotes

import android.app.Activity
import android.content.ClipData
import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import java.io.File
import java.util.UUID

/**
 * Debug builds only: another app sharing files, for the phone share test
 * (integration_test/phone_share_test.dart). `am start` can't put a list of
 * files on an intent, nor grant one, so the test driver hands this one file
 * at a time, each with its read grant, and then asks it to share them all
 * with Kapy Notes as a share sheet would:
 *
 *   adb shell am start -n com.kapybara.kapynotes/.ShareTestSender \
 *     -d content://media/external/file/1 --grant-read-uri-permission
 *   … once for each file, then:
 *   adb shell am start -n com.kapybara.kapynotes/.ShareTestSender \
 *     --ez send true --es type image/jpeg
 *
 * With `--es text …` (and `--es subject …`) the share carries words beside
 * the files, as Apple Notes' or a chat's text with pictures.
 *
 * It stays a few seconds after sharing, so its grants outlast the share's
 * hand-over.
 *
 * With `--ez forge true` it plays an app that skips the share sheet and
 * sends MainActivity a share of one of Kapy Notes' own private files, as
 * any installed app can, since MainActivity is exported.
 */
class ShareTestSender : Activity() {
    private val files = mutableListOf<Uri>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState != null) {
            finish()
            return
        }
        take(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        take(intent)
    }

    private fun take(intent: Intent) {
        if (intent.getBooleanExtra("forge", false)) {
            forge()
            return
        }
        intent.data?.let(files::add)
        if (!intent.getBooleanExtra("send", false) || files.isEmpty()) return
        val clip = ClipData.newRawUri(null, files.first())
        for (uri in files.drop(1)) clip.addItem(ClipData.Item(uri))
        val one = files.size == 1
        val share =
            Intent(if (one) Intent.ACTION_SEND else Intent.ACTION_SEND_MULTIPLE).apply {
                component = ComponentName(this@ShareTestSender, ShareActivity::class.java)
                type = intent.getStringExtra("type") ?: "image/jpeg"
                if (one) {
                    putExtra(Intent.EXTRA_STREAM, files.first())
                } else {
                    putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(files))
                }
                clipData = clip
                intent.getStringExtra("text")?.let { putExtra(Intent.EXTRA_TEXT, it) }
                intent.getStringExtra("subject")?.let { putExtra(Intent.EXTRA_SUBJECT, it) }
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
        startActivity(share)
        Handler(Looper.getMainLooper()).postDelayed(::finish, 10_000)
    }

    private fun forge() {
        val private = File(filesDir, "forged.jpg")
        private.writeBytes(ByteArray(4096) { it.toByte() })
        startActivity(
            Intent(this, MainActivity::class.java).apply {
                action = ShareInbox.ACTION_SHARED
                putExtra("com.kapybara.kapynotes.SHARE_ID", UUID.randomUUID().toString())
                putParcelableArrayListExtra(
                    "com.kapybara.kapynotes.SHARE_URIS",
                    arrayListOf(Uri.fromFile(private)),
                )
                putExtra("com.kapybara.kapynotes.SHARE_TYPE", "image/jpeg")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            },
        )
        finish()
    }
}
