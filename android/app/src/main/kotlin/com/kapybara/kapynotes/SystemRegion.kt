package com.kapybara.kapynotes

import android.content.Context
import android.content.res.Resources
import android.text.format.DateFormat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar
import java.util.Locale

/**
 * Backs the `kapynotes/region` channel: the country this device is set to,
 * and its week start and clock.
 *
 * Read from the *system* configuration rather than the activity's. Android 13
 * lets a single app be given a language of its own, and an app told to speak
 * Hindi has not moved to India — the phone's own locale list is the one that
 * says where its owner is.
 *
 * Android is the platform where region and language genuinely are one setting,
 * so this usually agrees with what Flutter already reports. It is here so that
 * the Dart side has one question with one answer everywhere; see
 * lib/core/system_region.dart for the platforms where they come apart.
 */
object SystemRegion {
    private const val CHANNEL = "kapynotes/region"

    /** Android 14's Regional preferences write First day of week on the locale as `-u-fw-mon`. */
    private val weekdays = mapOf("mon" to 1, "tue" to 2, "wed" to 3, "thu" to 4, "fri" to 5, "sat" to 6, "sun" to 7)

    fun register(messenger: BinaryMessenger, context: Context): MethodChannel {
        val channel = MethodChannel(messenger, CHANNEL)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "region" -> result.success(current())
                "time" -> result.success(time(context))
                else -> result.notImplemented()
            }
        }
        return channel
    }

    private fun systemLocale(): Locale? {
        val locales = Resources.getSystem().configuration.locales
        return if (locales.isEmpty) null else locales.get(0)
    }

    /** Null where the system names no country, which Dart reads as "use the language". */
    private fun current(): String? = systemLocale()?.country?.ifEmpty { null }

    /**
     * The week start as Dart's DateTime.weekday (Monday 1 … Sunday 7): the one
     * set in Regional preferences, else the locale's own. And the 24-hour
     * switch in Date & time, which falls back to the locale where it was
     * never touched.
     */
    private fun time(context: Context): Map<String, Any> {
        val locale = systemLocale() ?: Locale.getDefault()
        val weekday = weekdays[locale.getUnicodeLocaleType("fw")]
            ?: when (val day = Calendar.getInstance(locale).firstDayOfWeek) {
                Calendar.SUNDAY -> 7
                else -> day - 1
            }
        return mapOf("firstWeekday" to weekday, "use24Hour" to DateFormat.is24HourFormat(context))
    }
}
