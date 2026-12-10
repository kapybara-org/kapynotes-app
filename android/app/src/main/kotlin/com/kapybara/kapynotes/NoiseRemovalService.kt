package com.kapybara.kapynotes

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Remove noise carrying on while the app is out of sight.
 *
 * The cleaning runs in Dart (lib/audio/noise_removal.dart). This holds the
 * app up while it does, as a foreground service of type mediaProcessing, the
 * type for this work, on Android 15 and later, and dataSync before it. Its
 * notification names the recording and says how far along it is, and when a
 * run made its copy with the app out of sight it leaves "Noise removed",
 * which opens the note. Notifications are never asked for on its account:
 * without them the run goes on all the same, unseen.
 *
 * Declared with `stopWithTask`: swiping the app away from Recents ends the
 * run with it, and the next launch carries on from the pieces it finished.
 */
class NoiseRemovalService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // One asked to start must reach startForeground before it may stop,
        // so a run that ended meanwhile is still shown for that moment.
        if (intent?.action == ACTION_SHOW) goForeground(startId) else stop(startId)
        return START_NOT_STICKY
    }

    /** Android 15's daily cap on this kind of work: the run goes on unseen. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        running = false
        stop(startId)
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    private fun goForeground(startId: Int) {
        try {
            val notification = progress(this)
            when {
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM -> startForeground(
                    PROGRESS_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING,
                )
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q -> startForeground(
                    PROGRESS_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                )
                else -> startForeground(PROGRESS_ID, notification)
            }
        } catch (error: RuntimeException) {
            Log.w(TAG, "Could not keep noise removal going in the background", error)
            running = false
            stop(startId)
        }
    }

    private fun stop(startId: Int) {
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf(startId)
    }

    companion object {
        private const val TAG = "KapyNotes"

        /** A tap on either notification: lib/core/quick_capture.dart's `noiseRemoved`. */
        const val ACTION_OPEN = "com.kapybara.kapynotes.OPEN_NOISE_REMOVED"
        private const val EXTRA_NOTE = "note"

        private const val ACTION_SHOW = "com.kapybara.kapynotes.noise.SHOW"
        private const val CHANNEL_ID = "noise_removal"
        private const val PROGRESS_ID = 0x4e52

        private data class Run(val name: String, val note: String?, val percent: Int = 0)

        /** The runs going now, oldest first; the notification follows the oldest. Main thread only. */
        private val runs = LinkedHashMap<String, Run>()

        /** Asked to start, and not since stopped. Main thread only. */
        private var running = false

        /** Backs the "kapynotes/noise_background" channel (lib/audio/noise_background.dart). */
        fun register(context: Context, messenger: BinaryMessenger) {
            val app = context.applicationContext
            MethodChannel(messenger, "kapynotes/noise_background").setMethodCallHandler { call, result ->
                val hash = call.argument<String>("hash")
                if (hash == null) {
                    result.success(null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "begin" -> begin(app, hash, call.argument<String>("name").orEmpty(), call.argument("note"))
                    "progress" -> progress(app, hash, call.argument<Int>("percent") ?: 0)
                    "end" -> end(
                        app,
                        hash,
                        notify = call.argument<Boolean>("notify") == true,
                        name = call.argument<String>("name").orEmpty(),
                        note = call.argument("note"),
                    )
                    else -> {
                        result.notImplemented()
                        return@setMethodCallHandler
                    }
                }
                result.success(null)
            }
        }

        /** What Dart is told the app was opened for, from a tap on either notification. */
        fun launchName(intent: Intent): String =
            intent.getStringExtra(EXTRA_NOTE)?.let { "noiseRemoved:$it" } ?: "open"

        /** Dart is gone, and its runs with it: the next launch carries them on. */
        fun abandon(context: Context) {
            runs.clear()
            hide(context)
        }

        private fun begin(context: Context, hash: String, name: String, note: String?) {
            runs[hash] = Run(name, note, runs[hash]?.percent ?: 0)
            if (running) {
                post(context)
                return
            }
            try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, NoiseRemovalService::class.java).setAction(ACTION_SHOW),
                )
                running = true
            } catch (error: RuntimeException) {
                Log.w(TAG, "Could not show noise removal outside the app", error)
            }
        }

        private fun progress(context: Context, hash: String, percent: Int) {
            val run = runs[hash] ?: return
            if (run.percent == percent) return
            runs[hash] = run.copy(percent = percent)
            if (running) post(context)
        }

        private fun end(context: Context, hash: String, notify: Boolean, name: String, note: String?) {
            runs.remove(hash)
            if (runs.isEmpty()) hide(context) else if (running) post(context)
            if (notify) removed(context, hash, name, note)
        }

        private fun hide(context: Context) {
            if (!running) return
            running = false
            try {
                context.startService(Intent(context, NoiseRemovalService::class.java))
            } catch (error: RuntimeException) {
                context.stopService(Intent(context, NoiseRemovalService::class.java))
            }
        }

        private fun post(context: Context) {
            try {
                context.getSystemService(NotificationManager::class.java)
                    ?.notify(PROGRESS_ID, progress(context))
            } catch (error: SecurityException) {
                Log.w(TAG, "Could not update noise removal's notification", error)
            }
        }

        /**
         * "Removing noise · 42%" over the recording's name. The name is the
         * note's own words, so a locked phone set to hide sensitive content
         * shows only the first line.
         */
        private fun progress(context: Context): Notification {
            ensureChannel(context)
            val run = runs.values.firstOrNull()
            val title = context.getString(R.string.noise_removing, run?.percent ?: 0)
            val text = when {
                run == null -> null
                runs.size > 1 -> context.getString(R.string.noise_and_more, run.name, runs.size - 1)
                else -> run.name
            }
            return builder(context, title)
                .setContentText(text)
                .setContentIntent(openIntent(context, run?.note, PROGRESS_ID))
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                .build()
        }

        private fun removed(context: Context, hash: String, name: String, note: String?) {
            ensureChannel(context)
            val notification = builder(context, context.getString(R.string.noise_removed))
                .setContentText(name)
                .setContentIntent(openIntent(context, note, hash.hashCode()))
                .setAutoCancel(true)
                .setCategory(NotificationCompat.CATEGORY_STATUS)
                .build()
            try {
                context.getSystemService(NotificationManager::class.java)?.notify(hash, DONE_ID, notification)
            } catch (error: SecurityException) {
                Log.w(TAG, "Could not say noise was removed", error)
            }
        }

        private const val DONE_ID = 0x4e44

        private fun builder(context: Context, title: String): NotificationCompat.Builder {
            val hidden = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_dictate)
                .setContentTitle(title)
                .build()
            return NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_dictate)
                .setContentTitle(title)
                .setSilent(true)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setPublicVersion(hidden)
        }

        /** Quiet: it is news, never an alarm. */
        private fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            if (manager.getNotificationChannel(CHANNEL_ID) != null) return
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    context.getString(R.string.noise_channel),
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = context.getString(R.string.noise_channel_description)
                },
            )
        }

        private fun openIntent(context: Context, note: String?, code: Int): PendingIntent =
            PendingIntent.getActivity(
                context,
                code,
                Intent(context, MainActivity::class.java)
                    .setAction(ACTION_OPEN)
                    .apply { if (note != null) putExtra(EXTRA_NOTE, note) }
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
    }
}
