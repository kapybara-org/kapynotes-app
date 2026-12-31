package com.kapybara.kapynotes

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.ContentUris
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.database.Cursor
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract
import android.provider.CalendarContract.Attendees
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Events
import android.provider.CalendarContract.Instances
import androidx.core.app.ActivityCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Backs the `kapynotes/calendar` channel on Android: the phone's own
 * calendars through CalendarContract, read only
 * (lib/calendar/android_calendar.dart). They include every Google account on
 * the phone, so Android needs no Google sign-in of its own.
 *
 * `status` and `request` answer `allowed`, `denied` or `notAsked`, as
 * [Permissions] reads them; `request` shows Android's question for
 * READ_CALENDAR when it still can. `calendars` lists every calendar with its
 * account, and `events` reads the Instances of some calendars between two
 * instants, repeats expanded, each with its attendees. While Dart is
 * `watch`ing, a change anywhere in CalendarContract is passed on as
 * `changed`, with nothing in it: Dart reads again. Nothing is kept here.
 * Each calendar and event says what keeps it from being changed (`lock`),
 * and each event its `version`, as [PhoneCalendarWriter] reads them. `change`
 * and `delete` are that writer's, run off the main thread; they need
 * WRITE_CALENDAR (`requestWrite`, asked on the first change and declared only
 * in debug builds until changing events ships), and without it they answer
 * `needsPermission`.
 *
 * `add` is Add to calendar (lib/calendar/add_to_calendar.dart): the calendar
 * app's own insert screen, filled in with `{title, notes, startMillis,
 * endMillis, allDay}`, where the person saves it. It needs no permission, and
 * answers false when no calendar app takes it.
 */
class PhoneCalendar private constructor(
    private val activity: Activity,
    private val channel: MethodChannel,
) {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var observer: ContentObserver? = null
    private var asking: MethodChannel.Result? = null
    private var askingFor = Manifest.permission.READ_CALENDAR

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(status())
            "request" -> request(result, Manifest.permission.READ_CALENDAR)
            "writeStatus" -> result.success(writeStatus())
            "requestWrite" -> request(result, Manifest.permission.WRITE_CALENDAR)
            "calendars" -> read(result) { calendars() }
            "events" -> {
                val ids = (call.argument<List<*>>("calendars") ?: emptyList<Any>())
                    .mapNotNull { (it as? String)?.toLongOrNull() }
                val start = call.argument<Number>("startMillis")?.toLong()
                val end = call.argument<Number>("endMillis")?.toLong()
                if (start == null || end == null || start >= end) {
                    result.error("failed", "no window", null)
                    return
                }
                read(result) { events(ids, start, end) }
            }
            "add" -> result.success(add(call))
            "change" -> write(result, call) { writer, arguments -> writer.change(arguments) }
            "delete" -> write(result, call) { writer, arguments -> writer.delete(arguments) }
            "watch" -> {
                watch()
                result.success(null)
            }
            "unwatch" -> {
                unwatch()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun add(call: MethodCall): Boolean {
        val start = call.argument<Number>("startMillis")?.toLong() ?: return false
        val end = call.argument<Number>("endMillis")?.toLong() ?: return false
        if (end < start) return false
        val intent = Intent(Intent.ACTION_INSERT)
            .setData(Events.CONTENT_URI)
            .putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, start)
            .putExtra(CalendarContract.EXTRA_EVENT_END_TIME, end)
            .putExtra(CalendarContract.EXTRA_EVENT_ALL_DAY, call.argument<Boolean>("allDay") == true)
            .putExtra(Events.TITLE, call.argument<String>("title"))
            .putExtra(Events.DESCRIPTION, call.argument<String>("notes"))
        return try {
            activity.startActivity(intent)
            true
        } catch (error: ActivityNotFoundException) {
            false
        } catch (error: SecurityException) {
            false
        }
    }

    private fun status(): String = Permissions.state(activity, Manifest.permission.READ_CALENDAR)

    /**
     * Where changing events stands. WRITE_CALENDAR is declared only in debug
     * builds until changing events ships; a store build reads `notAsked`
     * and is never asked.
     */
    private fun writeStatus(): String = Permissions.state(activity, Manifest.permission.WRITE_CALENDAR)

    /** Asks Android for [permission], once at a time. */
    private fun request(result: MethodChannel.Result, permission: String) {
        val now = Permissions.state(activity, permission)
        if (now == "allowed" || asking != null) {
            result.success(now)
            return
        }
        asking = result
        askingFor = permission
        ActivityCompat.requestPermissions(activity, arrayOf(permission), REQUEST_CODE)
    }

    /** The activity passing on the answer to [request]'s question. */
    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != REQUEST_CODE) return
        val done = asking ?: return
        asking = null
        done.success(
            if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                "allowed"
            } else {
                "denied"
            },
        )
    }

    /** Reads off the main thread, and answers nothing until access is given. */
    private fun read(result: MethodChannel.Result, reading: () -> List<Map<String, Any?>>) {
        if (status() != "allowed") {
            result.success(emptyList<Any>())
            return
        }
        worker.execute {
            val answer = try {
                reading()
            } catch (error: SecurityException) {
                emptyList()
            } catch (error: RuntimeException) {
                null
            }
            main.post {
                if (answer == null) result.error("failed", "calendar unreadable", null) else result.success(answer)
            }
        }
    }

    /**
     * Writes off the main thread, after reading the event again. Without
     * WRITE_CALENDAR nothing is tried.
     */
    private fun write(
        result: MethodChannel.Result,
        call: MethodCall,
        writing: (PhoneCalendarWriter, Map<String, Any?>) -> Map<String, Any?>,
    ) {
        val arguments = (call.arguments as? Map<*, *>)
            ?.entries
            ?.associate { (key, value) -> key.toString() to value }
            ?: emptyMap()
        if (status() != "allowed" || Permissions.state(activity, Manifest.permission.WRITE_CALENDAR) != "allowed") {
            result.success(mapOf("outcome" to "needsPermission"))
            return
        }
        worker.execute {
            val answer = writing(PhoneCalendarWriter(activity.contentResolver, ::event), arguments)
            main.post { result.success(answer) }
        }
    }

    /** The event a write named, as `events` reads it, for a change made elsewhere. */
    private fun event(arguments: Map<String, Any?>): Map<String, Any?>? {
        val calendar = (arguments["calendar"] as? String)?.toLongOrNull() ?: return null
        val id = ((arguments["occurrenceId"] ?: arguments["id"]) as? String)?.toLongOrNull() ?: return null
        val at = (arguments["occurrenceMillis"] ?: arguments["atMillis"]) as? Number ?: return null
        val day = 86_400_000L
        val found = events(listOf(calendar), at.toLong() - 2 * day, at.toLong() + 2 * day)
            .filter { it["id"] == id.toString() }
        return found.minByOrNull { kotlin.math.abs((it["begin"] as Long) - at.toLong()) }
    }

    private fun calendars(): List<Map<String, Any?>> {
        val projection = arrayOf(
            Calendars._ID,
            Calendars.CALENDAR_DISPLAY_NAME,
            Calendars.CALENDAR_COLOR,
            Calendars.ACCOUNT_NAME,
            Calendars.ACCOUNT_TYPE,
            Calendars.VISIBLE,
            Calendars.CALENDAR_ACCESS_LEVEL,
            Calendars.OWNER_ACCOUNT,
        )
        val calendars = mutableListOf<Map<String, Any?>>()
        activity.contentResolver.query(
            Calendars.CONTENT_URI,
            projection,
            null,
            null,
            "${Calendars.ACCOUNT_NAME}, ${Calendars.CALENDAR_DISPLAY_NAME}",
        )?.use { row ->
            while (row.moveToNext()) {
                calendars += mapOf(
                    "id" to row.getLong(0).toString(),
                    "name" to row.text(1),
                    "color" to if (row.isNull(2)) null else hex(row.getInt(2)),
                    "account" to row.text(3),
                    "accountType" to row.text(4),
                    "visible" to (row.isNull(5) || row.getInt(5) != 0),
                    "lock" to PhoneCalendarWriter.calendarLock(row.getInt(6), row.text(7)),
                )
            }
        }
        return calendars
    }

    private fun events(ids: List<Long>, start: Long, end: Long): List<Map<String, Any?>> {
        if (ids.isEmpty()) return emptyList()
        val uri = Instances.CONTENT_URI.buildUpon().also {
            ContentUris.appendId(it, start)
            ContentUris.appendId(it, end)
        }.build()
        val projection = arrayOf(
            Instances.EVENT_ID,
            Instances.CALENDAR_ID,
            Instances.BEGIN,
            Instances.END,
            Instances.ALL_DAY,
            Instances.TITLE,
            Instances.EVENT_LOCATION,
            Instances.DESCRIPTION,
            Instances.STATUS,
            Instances.SELF_ATTENDEE_STATUS,
            Instances.ORGANIZER,
            Instances.OWNER_ACCOUNT,
            Instances.RRULE,
            Instances.RDATE,
            Instances.ORIGINAL_ID,
            Instances.ORIGINAL_INSTANCE_TIME,
            Instances.UID_2445,
            Instances.CALENDAR_ACCESS_LEVEL,
            Instances.GUESTS_CAN_MODIFY,
            *PhoneCalendarWriter.VERSION_COLUMNS,
        )
        val instances = mutableListOf<MutableMap<String, Any?>>()
        activity.contentResolver.query(
            uri,
            projection,
            "${Instances.CALENDAR_ID} IN (${ids.joinToString(",") { "?" }})",
            ids.map { it.toString() }.toTypedArray(),
            "${Instances.BEGIN} ASC",
        )?.use { row ->
            while (row.moveToNext()) {
                val calendarLock = PhoneCalendarWriter.calendarLock(row.getInt(17), row.text(11))
                instances += mutableMapOf(
                    "id" to row.getLong(0).toString(),
                    "calendar" to row.getLong(1).toString(),
                    "begin" to row.getLong(2),
                    "end" to if (row.isNull(3)) null else row.getLong(3),
                    "allDay" to (row.getInt(4) != 0),
                    "title" to row.text(5),
                    "location" to row.text(6),
                    "description" to row.text(7),
                    "status" to if (row.isNull(8)) null else row.getInt(8),
                    "selfStatus" to if (row.isNull(9)) null else row.getInt(9),
                    "organizer" to row.text(10),
                    "owner" to row.text(11),
                    "repeats" to (row.text(12) != null || row.text(13) != null),
                    "originalId" to row.text(14),
                    "originalBegin" to if (row.isNull(15)) null else row.getLong(15),
                    "uid" to row.text(16),
                    "lock" to PhoneCalendarWriter.eventLock(
                        calendarLock,
                        row.text(10),
                        row.text(11),
                        !row.isNull(18) && row.getInt(18) != 0,
                    ),
                    "version" to PhoneCalendarWriter.version(row, VERSION_AT),
                )
            }
        }
        val attendees = attendees(instances.mapNotNull { (it["id"] as String).toLongOrNull() }.distinct())
        for (instance in instances) instance["attendees"] = attendees[instance["id"]] ?: emptyList<Any>()
        return instances
    }

    /** Each event's attendees, by its id, read a few hundred events at a time. */
    private fun attendees(eventIds: List<Long>): Map<String, List<Map<String, Any?>>> {
        val byEvent = mutableMapOf<String, MutableList<Map<String, Any?>>>()
        val projection = arrayOf(
            Attendees.EVENT_ID,
            Attendees.ATTENDEE_NAME,
            Attendees.ATTENDEE_EMAIL,
            Attendees.ATTENDEE_STATUS,
            Attendees.ATTENDEE_RELATIONSHIP,
            Attendees.ATTENDEE_TYPE,
        )
        for (chunk in eventIds.chunked(400)) {
            activity.contentResolver.query(
                Attendees.CONTENT_URI,
                projection,
                "${Attendees.EVENT_ID} IN (${chunk.joinToString(",") { "?" }})",
                chunk.map { it.toString() }.toTypedArray(),
                null,
            )?.use { row ->
                while (row.moveToNext()) {
                    byEvent.getOrPut(row.getLong(0).toString()) { mutableListOf() } += mapOf(
                        "name" to row.text(1),
                        "email" to row.text(2),
                        "status" to if (row.isNull(3)) null else row.getInt(3),
                        "relationship" to if (row.isNull(4)) null else row.getInt(4),
                        "type" to if (row.isNull(5)) null else row.getInt(5),
                    )
                }
            }
        }
        return byEvent
    }

    private fun watch() {
        if (observer != null) return
        val watching = object : ContentObserver(main) {
            override fun onChange(selfChange: Boolean) {
                channel.invokeMethod("changed", null)
            }
        }
        try {
            activity.contentResolver.registerContentObserver(CalendarContract.CONTENT_URI, true, watching)
            observer = watching
        } catch (error: SecurityException) {
            observer = null
        }
    }

    private fun unwatch() {
        observer?.let { activity.contentResolver.unregisterContentObserver(it) }
        observer = null
    }

    fun close() {
        unwatch()
        channel.setMethodCallHandler(null)
        asking?.success(Permissions.state(activity, askingFor))
        asking = null
        worker.shutdown()
    }

    private fun Cursor.text(index: Int): String? =
        if (isNull(index)) null else getString(index)?.takeIf { it.isNotBlank() }

    private fun hex(color: Int): String = String.format("#%06X", color and 0xFFFFFF)

    companion object {
        private const val CHANNEL = "kapynotes/calendar"
        private const val REQUEST_CODE = 0x4341
        private const val VERSION_AT = 19

        fun register(activity: Activity, messenger: BinaryMessenger): PhoneCalendar {
            val channel = MethodChannel(messenger, CHANNEL)
            val calendar = PhoneCalendar(activity, channel)
            channel.setMethodCallHandler(calendar::handle)
            return calendar
        }
    }
}
