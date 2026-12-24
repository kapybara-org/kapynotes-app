package com.kapybara.kapynotes

import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.appupdate.AppUpdateOptions
import com.google.android.play.core.install.InstallStateUpdatedListener
import com.google.android.play.core.install.model.AppUpdateType
import com.google.android.play.core.install.model.InstallStatus
import com.google.android.play.core.install.model.UpdateAvailability
import com.google.android.play.core.review.ReviewManagerFactory
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Backs the `kapynotes/store_update` channel: whether Google Play has a newer
 * version for this install, that version's code, how many days Play has
 * offered it and whether it is already downloaded, and Play's own flexible
 * update, which downloads it while the
 * app stays in use and installs it on `restart`.
 *
 * Play answers only for a copy it installed. A sideloaded or debug build, or
 * a phone without Play, fails the request, and Dart reads that as no answer
 * rather than as up to date, or opens the store's page instead. Play names a
 * release by its version code alone, so Dart finds the version number in the
 * changelog.
 *
 * `open` answers `downloading` once the person accepts Play's sheet or a
 * download is already running, `declined` when they close the sheet,
 * `downloaded` when the update already waits for a restart, and null when
 * Play can't run it here. A download's end comes back to Dart as
 * `installState`: `downloaded`, or `failed` when it stopped.
 *
 * `review` shows Play's own rating card, untouched, and answers once it has
 * gone: true when Play ran the flow, which says nothing of whether the card
 * showed, and false when Play couldn't. `reviewable` says whether Play
 * installed this copy, the only kind its card can rate.
 */
object StoreUpdate {
    private const val CHANNEL = "kapynotes/store_update"

    fun register(messenger: BinaryMessenger, activity: Activity) {
        val manager by lazy { AppUpdateManagerFactory.create(activity.applicationContext) }
        val channel = MethodChannel(messenger, CHANNEL)
        var listener: InstallStateUpdatedListener? = null

        fun listen() {
            if (listener != null) return
            val heard = InstallStateUpdatedListener { state ->
                val told = when (state.installStatus()) {
                    InstallStatus.DOWNLOADED -> "downloaded"
                    InstallStatus.FAILED, InstallStatus.CANCELED -> "failed"
                    else -> return@InstallStateUpdatedListener
                }
                listener?.let { manager.unregisterListener(it) }
                listener = null
                channel.invokeMethod("installState", told)
            }
            listener = heard
            manager.registerListener(heard)
        }

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "check" -> manager.appUpdateInfo
                    .addOnSuccessListener { info ->
                        result.success(
                            when (info.updateAvailability()) {
                                UpdateAvailability.UPDATE_AVAILABLE -> mapOf(
                                    "available" to true,
                                    "versionCode" to info.availableVersionCode(),
                                    "staleDays" to info.clientVersionStalenessDays(),
                                    "downloaded" to (info.installStatus() == InstallStatus.DOWNLOADED),
                                )
                                UpdateAvailability.UPDATE_NOT_AVAILABLE -> mapOf("available" to false)
                                else -> null
                            },
                        )
                    }
                    .addOnFailureListener { result.success(null) }
                "open" -> manager.appUpdateInfo
                    .addOnSuccessListener { info ->
                        val status = info.installStatus()
                        when {
                            status == InstallStatus.DOWNLOADED -> result.success("downloaded")
                            status == InstallStatus.DOWNLOADING || status == InstallStatus.PENDING -> {
                                listen()
                                result.success("downloading")
                            }
                            info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE &&
                                info.isUpdateTypeAllowed(AppUpdateType.FLEXIBLE) ->
                                manager.startUpdateFlow(
                                    info,
                                    activity,
                                    AppUpdateOptions.defaultOptions(AppUpdateType.FLEXIBLE),
                                )
                                    .addOnSuccessListener { code ->
                                        when (code) {
                                            Activity.RESULT_OK -> {
                                                listen()
                                                result.success("downloading")
                                            }
                                            Activity.RESULT_CANCELED -> result.success("declined")
                                            else -> result.success(null)
                                        }
                                    }
                                    .addOnFailureListener { result.success(null) }
                            else -> result.success(null)
                        }
                    }
                    .addOnFailureListener { result.success(null) }
                "reviewable" -> result.success(installedByPlay(activity))
                "review" -> {
                    val reviews = ReviewManagerFactory.create(activity.applicationContext)
                    reviews.requestReviewFlow()
                        .addOnSuccessListener { info ->
                            reviews.launchReviewFlow(activity, info)
                                .addOnCompleteListener { result.success(true) }
                        }
                        .addOnFailureListener { result.success(false) }
                }
                "restart" -> manager.completeUpdate()
                    .addOnSuccessListener { result.success(null) }
                    .addOnFailureListener { error -> result.error("restart", error.message, null) }
                else -> result.notImplemented()
            }
        }
    }

    private fun installedByPlay(context: Context): Boolean {
        val name = context.packageName
        val installer = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                context.packageManager.getInstallSourceInfo(name).installingPackageName
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getInstallerPackageName(name)
            }
        } catch (error: PackageManager.NameNotFoundException) {
            null
        }
        return installer == "com.android.vending"
    }
}
