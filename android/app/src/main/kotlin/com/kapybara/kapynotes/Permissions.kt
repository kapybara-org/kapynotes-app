package com.kapybara.kapynotes

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Backs the `kapynotes/permissions` channel: where the microphone, camera and
 * calendars stand with Android (lib/core/permissions.dart).
 *
 * `read` answers `{microphone, camera, calendars}`, each `allowed`, `denied` or
 * `notAsked`. It only checks and never shows Android's question. The app's
 * page in Settings, where an answer is changed, is opened by
 * `kapynotes/camera`'s `openSettings`.
 *
 * Android never says whether a permission was refused or just not asked yet.
 * The one sign is that it still offers a reason to ask again, which it does
 * only after a refusal, so that is `denied`. After "Don't ask again" the sign
 * is gone and the permission reads `notAsked`; Settings leads to the same
 * page for either.
 */
object Permissions {
    private const val CHANNEL = "kapynotes/permissions"

    fun register(messenger: BinaryMessenger, activity: Activity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "read" -> result.success(
                    mapOf(
                        "microphone" to state(activity, Manifest.permission.RECORD_AUDIO),
                        "camera" to state(activity, Manifest.permission.CAMERA),
                        "calendars" to state(activity, Manifest.permission.READ_CALENDAR),
                    ),
                )
                else -> result.notImplemented()
            }
        }
    }

    fun state(activity: Activity, permission: String): String = when {
        ContextCompat.checkSelfPermission(activity, permission) ==
            PackageManager.PERMISSION_GRANTED -> "allowed"
        ActivityCompat.shouldShowRequestPermissionRationale(activity, permission) -> "denied"
        else -> "notAsked"
    }
}
