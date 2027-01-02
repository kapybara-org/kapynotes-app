package com.kapybara.kapynotes

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.TileService

/**
 * A pull-down tile that opens the app on one action and does not stay on.
 *
 * It is a door, like a widget: the action on the intent is the whole of what
 * it has to say. [startActivityAndCollapse] takes a [PendingIntent] from
 * Android 14; the older call is the one below that.
 */
private fun openFromTile(tile: TileService, action: String) {
    val intent =
        Intent(tile, MainActivity::class.java).apply {
            this.action = action
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
        val pending =
            PendingIntent.getActivity(
                tile,
                action.hashCode(),
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        tile.startActivityAndCollapse(pending)
    } else {
        @Suppress("DEPRECATION")
        tile.startActivityAndCollapse(intent)
    }
}

/** New note, from the pull-down shade. */
class NewNoteTile : TileService() {
    override fun onClick() {
        openFromTile(this, MainActivity.NEW_NOTE)
    }
}

/** New voice note, from the pull-down shade. */
class NewVoiceNoteTile : TileService() {
    override fun onClick() {
        openFromTile(this, MainActivity.NEW_VOICE_NOTE)
    }
}

/** Call Kapy, from the pull-down shade. */
class CallKapyTile : TileService() {
    override fun onClick() {
        openFromTile(this, QuickAction.CALL.intentAction)
    }
}
