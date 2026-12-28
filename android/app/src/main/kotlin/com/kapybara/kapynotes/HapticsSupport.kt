package com.kapybara.kapynotes

import android.app.Activity
import android.media.AudioManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Backs the `kapynotes/haptics` channel (lib/core/haptics.dart): whether a
 * haptic would be heard where it mustn't be. A call ringing or under way, in
 * any app, sets the audio mode; a recording, the app's own or another's,
 * shows among the active recordings. Neither needs a permission to read.
 */
object HapticsSupport {
    private const val CHANNEL = "kapynotes/haptics"

    fun register(messenger: BinaryMessenger, activity: Activity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "busy" -> {
                    val audio = activity.getSystemService(AudioManager::class.java)
                    val mode = audio?.mode
                    result.success(
                        mode == AudioManager.MODE_RINGTONE ||
                            mode == AudioManager.MODE_IN_CALL ||
                            mode == AudioManager.MODE_IN_COMMUNICATION ||
                            audio?.activeRecordingConfigurations?.isNotEmpty() == true,
                    )
                }
                else -> result.notImplemented()
            }
        }
    }
}
