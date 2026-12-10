package com.kapybara.kapynotes

import android.app.Activity
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Backs the `kapynotes/screen_capture` channel: while a link code shows, the
 * window is FLAG_SECURE, so screenshots, recordings and casting show it black
 * and it stays out of the recent apps' picture. See
 * lib/core/screen_capture.dart.
 */
object ScreenCapture {
    private const val CHANNEL = "kapynotes/screen_capture"

    fun register(messenger: BinaryMessenger, activity: Activity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "secure") {
                // Whether the window is FLAG_SECURE now, for the phone tests.
                val flags = activity.window.attributes.flags
                result.success((flags and WindowManager.LayoutParams.FLAG_SECURE) != 0)
                return@setMethodCallHandler
            }
            if (call.method != "protect") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            if (call.arguments == true) {
                activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            } else {
                activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
            result.success(false)
        }
    }
}
