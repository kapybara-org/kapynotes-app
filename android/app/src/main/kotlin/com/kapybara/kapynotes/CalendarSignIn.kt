package com.kapybara.kapynotes

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.os.Build
import android.os.Bundle
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Backs the `kapynotes/calendar_sign_in` channel on Android
 * (lib/calendar/calendar_redirects.dart): `signingCertificate` answers the
 * certificate that signed this install, whose SHA-1 names Microsoft's
 * redirect for the app (`msauth://com.kapybara.kapynotes/<hash>`). Play's
 * key, the upload key and each computer's debug key all differ, so it's read
 * from the install itself rather than written down anywhere.
 */
object CalendarSignIn {
    private const val CHANNEL = "kapynotes/calendar_sign_in"

    fun register(messenger: BinaryMessenger, activity: Activity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "signingCertificate" -> result.success(signingCertificate(activity)?.toByteArray())
                else -> result.notImplemented()
            }
        }
    }

    /**
     * The key that signs the app now: from Android 9, the last one in the
     * history of a key that was rotated, or the first of several signers;
     * before 9, the one signature there is.
     */
    private fun signingCertificate(activity: Activity): Signature? {
        val manager = activity.packageManager
        val name = activity.packageName
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signing = packageInfo(manager, name, PackageManager.GET_SIGNING_CERTIFICATES).signingInfo
                ?: return null
            return if (signing.hasMultipleSigners()) {
                signing.apkContentsSigners.firstOrNull()
            } else {
                signing.signingCertificateHistory.lastOrNull()
            }
        }
        @Suppress("DEPRECATION")
        return packageInfo(manager, name, PackageManager.GET_SIGNATURES).signatures?.firstOrNull()
    }

    private fun packageInfo(manager: PackageManager, name: String, flags: Int): PackageInfo =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            manager.getPackageInfo(name, PackageManager.PackageInfoFlags.of(flags.toLong()))
        } else {
            @Suppress("DEPRECATION")
            manager.getPackageInfo(name, flags)
        }
}

/**
 * Where Microsoft's sign-in page sends its answer
 * (`msauth://com.kapybara.kapynotes/<hash>?code=…&state=…`). The page runs in
 * a browser tab over the app, so this hands the answer to the app that's
 * already open, closing the tab on the way, and goes. app_links passes it to
 * Dart, which takes it only for the sign-in waiting with the same state.
 */
class CalendarRedirectActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val answer = intent?.data
        if (answer != null && answer.scheme == "msauth" && answer.host == packageName) {
            startActivity(
                Intent(this, MainActivity::class.java)
                    .setAction(Intent.ACTION_VIEW)
                    .setData(answer)
                    .addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP,
                    ),
            )
        }
        finish()
    }
}
