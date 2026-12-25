package com.kapybara.kapynotes

import android.app.Activity
import android.os.Bundle

/**
 * Kapy Notes in another app's Share list, for photos, videos and audio
 * (the manifest's filter). It only passes the share on: [ShareInbox.forward]
 * hands what was shared, with the read grant that came with it, to
 * [MainActivity], which copies it in its own task. This activity is never
 * seen and never kept, so neither Back nor Recents comes back to it, and a
 * share that has been passed on can't be passed on again.
 */
class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) {
            ShareInbox.forward(this, intent)?.let(::startActivity)
        }
        finish()
    }
}
