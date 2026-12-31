package com.kapybara.kapynotes

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.content.ContextCompat
import androidx.core.graphics.drawable.IconCompat

/**
 * A talk with Kapy, kept going while the app is out of sight (V5), as a call
 * is: the microphone stays open with the screen locked or another app in
 * front only from a foreground service of type microphone, and this one's
 * ongoing notification says only that Kapy is talking, where the talk is and
 * for how long, with Mute and a red hang-up named End. Never what was said.
 *
 * It plays and hears nothing itself: TalkAudio does that, and this exists
 * exactly as long as the talk is shown outside the app. Declared with
 * `stopWithTask`, so swiping the app away ends it with the talk.
 */
class TalkService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action
        when {
            action == ACTION_SHOW -> goForeground(startId)
            action != null && action in PRESSES -> if (!TalkAudio.press(action)) stop(startId)
            // ACTION_HIDE, and a restart with no intent: there is no talk.
            else -> stop(startId)
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        foreground = false
        super.onDestroy()
    }

    private fun goForeground(startId: Int) {
        try {
            val notification = notification(this)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            foreground = true
        } catch (error: RuntimeException) {
            // Android 14 refuses one started without the microphone in use:
            // the talk carries on while the app is in front.
            Log.w(TAG, "Could not keep the talk going in the background", error)
            stop(startId)
        }
    }

    private fun stop(startId: Int) {
        foreground = false
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf(startId)
    }

    companion object {
        private const val TAG = "KapyNotes"

        private const val ACTION_SHOW = "com.kapybara.kapynotes.talk.SHOW"
        private const val ACTION_HIDE = "com.kapybara.kapynotes.talk.HIDE"
        // Named as Dart's TalkPress names them.
        private const val ACTION_MUTE = "mute"
        private const val ACTION_UNMUTE = "unmute"
        private const val ACTION_END = "end"
        private const val ACTION_CARRY_ON = "carryOn"
        private val PRESSES = setOf(ACTION_MUTE, ACTION_UNMUTE, ACTION_END, ACTION_CARRY_ON)

        private const val CHANNEL_ID = "talk"
        private const val NOTIFICATION_ID = 0x54414C
        private const val EXTRA_REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing"

        /** Asked to start, and not since stopped. Main thread only. */
        private var running = false

        /**
         * In the foreground with the talk's notification. Only then may the
         * notification be posted again: Android refuses a call's notification
         * from a service that isn't (yet, or any more) in the foreground.
         * Main thread only.
         */
        private var foreground = false
        private var state = "listening"
        private var began = 0L

        /**
         * Shows the talk in [state] (Dart's TalkOutside), counting up from
         * [began], or brings what is shown up to date. Asked again before the
         * service is in the foreground, it only keeps the state, which the
         * service shows once it gets there. Never throws.
         */
        fun show(context: Context, state: String, began: Long) {
            this.state = state
            this.began = began
            if (foreground) {
                try {
                    context.getSystemService(NotificationManager::class.java)
                        ?.notify(NOTIFICATION_ID, notification(context))
                } catch (error: RuntimeException) {
                    Log.w(TAG, "Could not update the talk's notification", error)
                }
                return
            }
            if (running) return
            try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, TalkService::class.java).setAction(ACTION_SHOW),
                )
                running = true
            } catch (error: RuntimeException) {
                Log.w(TAG, "Could not show the talk outside the app", error)
            }
        }

        fun hide(context: Context) {
            if (!running) return
            running = false
            foreground = false
            try {
                context.startService(Intent(context, TalkService::class.java).setAction(ACTION_HIDE))
            } catch (error: RuntimeException) {
                context.stopService(Intent(context, TalkService::class.java))
            }
        }

        private fun notification(context: Context): Notification {
            ensureChannel(context)
            val muted = state == "muted"
            // Before the server is ready there is no talk time to count yet.
            val starting = state == "starting"
            val paused = state == "paused" || state == "callPaused"
            val words = when (state) {
                "starting" -> R.string.talk_starting
                "thinking" -> R.string.talk_thinking
                "speaking" -> R.string.talk_speaking
                "paused" -> R.string.talk_paused
                "callPaused" -> R.string.talk_call_paused
                "muted" -> R.string.talk_muted
                "reconnecting" -> R.string.talk_reconnecting
                else -> R.string.talk_listening
            }
            val end = pressIntent(context, ACTION_END)
            val builder = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_call)
                .setColor(ContextCompat.getColor(context, R.color.recording_orange))
                .setContentTitle(context.getString(R.string.talk_title))
                .setContentText(context.getString(words))
                .setContentIntent(openIntent(context))
                .setShowWhen(!starting)
                .setUsesChronometer(!starting)
                .setWhen(began)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            // Paused, Carry on takes Mute's place, from the lock screen too.
            if (paused) {
                builder.addAction(
                    R.drawable.ic_play,
                    context.getString(R.string.talk_carry_on),
                    pressIntent(context, ACTION_CARRY_ON),
                )
            } else {
                builder.addAction(
                    if (muted) R.drawable.ic_mic_off else R.drawable.ic_dictate,
                    context.getString(if (muted) R.string.talk_unmute else R.string.talk_mute),
                    pressIntent(context, if (muted) ACTION_UNMUTE else ACTION_MUTE),
                )
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                // A call's own look: the hang-up red, after Mute.
                val kapy = Person.Builder()
                    .setName(context.getString(R.string.talk_title))
                    .setIcon(kapyFace(context))
                    .setImportant(true)
                    .build()
                builder.setStyle(
                    NotificationCompat.CallStyle.forOngoingCall(kapy, end)
                        .setDeclineButtonColorHint(ContextCompat.getColor(context, R.color.talk_end_red)),
                )
            } else {
                builder.addAction(R.drawable.ic_call_end, context.getString(R.string.talk_end), end)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
                builder.addExtras(Bundle().apply { putBoolean(EXTRA_REQUEST_PROMOTED_ONGOING, true) })
            }
            return builder.build()
        }

        /** Who is on the line: Kapy, as the app's icon draws it. */
        private var face: IconCompat? = null

        private fun kapyFace(context: Context): IconCompat {
            face?.let { return it }
            val size = 288
            val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            for (layer in intArrayOf(R.mipmap.ic_launcher_background, R.mipmap.ic_launcher_foreground)) {
                ContextCompat.getDrawable(context, layer)?.apply {
                    setBounds(0, 0, size, size)
                    draw(canvas)
                }
            }
            return IconCompat.createWithAdaptiveBitmap(bitmap).also { face = it }
        }

        private fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            if (manager.getNotificationChannel(CHANNEL_ID) != null) return
            val channel = NotificationChannel(
                CHANNEL_ID,
                context.getString(R.string.talk_channel),
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = context.getString(R.string.talk_channel_description)
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            manager.createNotificationChannel(channel)
        }

        private fun openIntent(context: Context): PendingIntent =
            PendingIntent.getActivity(
                context,
                NOTIFICATION_ID,
                Intent(context, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

        private fun pressIntent(context: Context, action: String): PendingIntent =
            PendingIntent.getService(
                context,
                action.hashCode(),
                Intent(context, TalkService::class.java).setAction(action),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
    }
}
