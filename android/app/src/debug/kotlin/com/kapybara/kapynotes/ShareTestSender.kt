package com.kapybara.kapynotes

import android.app.Activity
import android.content.ClipData
import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper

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
 * It stays a few seconds after sharing, so its grants outlast the share's
 * hand-over.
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
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
        startActivity(share)
        Handler(Looper.getMainLooper()).postDelayed(::finish, 10_000)
    }
}
