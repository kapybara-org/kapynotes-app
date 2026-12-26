package com.kapybara.kapynotes

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Hands the reminders over again when the time zone changes, the clock is
 * set by hand, or alarm access is given, with the app closed.
 *
 * AlarmManager holds instants, and a reminder is the person's own wall-clock
 * time: 10:00 stays 10:00 after a flight. So this starts a Flutter engine of
 * its own, runs `rescheduleReminders` in lib/main.dart, which reads only the
 * scheduler's own file and hands its plan over in the zone the phone is in
 * now, and lets go once Dart says "done" on [CHANNEL], or after [TIMEOUT_MS].
 * The app's next start, resume or sync makes a full pass anyway.
 */
class ReminderClockReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action !in ACTIONS) return
        val app = context.applicationContext
        val pending = goAsync()
        val main = Handler(Looper.getMainLooper())
        main.post {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(app)
            loader.ensureInitializationCompleteAsync(app, null, main) {
                val engine = FlutterEngine(app)
                var finished = false
                val finish = Runnable {
                    if (!finished) {
                        finished = true
                        engine.destroy()
                        pending.finish()
                    }
                }
                MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
                    .setMethodCallHandler { call, result ->
                        result.success(null)
                        if (call.method == "done") main.post(finish)
                    }
                main.postDelayed(finish, TIMEOUT_MS)
                engine.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "rescheduleReminders"),
                )
            }
        }
    }

    private companion object {
        const val CHANNEL = "kapynotes/reminders"

        /**
         * Inside the 10 seconds Android gives a foreground broadcast, which
         * TIME_SET is sent as; a reschedule left over finishes at the next
         * start or resume.
         */
        const val TIMEOUT_MS = 9_000L

        val ACTIONS = setOf(
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_TIME_CHANGED,
            "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED",
        )
    }
}
