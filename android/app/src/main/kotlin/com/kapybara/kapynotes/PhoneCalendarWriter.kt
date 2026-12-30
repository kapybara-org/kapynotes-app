package com.kapybara.kapynotes

import android.content.ContentProviderOperation
import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.OperationApplicationException
import android.database.Cursor
import android.provider.CalendarContract
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Events
import java.security.MessageDigest
import java.util.TimeZone
import kotlin.math.max
import kotlin.math.roundToLong

/**
 * The channel's `change` and `delete` (lib/calendar/device_calendar.dart's
 * DeviceCalendarWriter): finds the event row Dart read, writes only while its
 * version, a digest of [VERSION_COLUMNS], is still the one read, and answers
 * `{outcome, version, event}`. The check and the write are one batch, so a
 * sync landing between them fails the write instead of being overwritten.
 *
 * One occurrence of a series is written as an exception, the row Calendar
 * keeps for an occurrence that differs, and deleted as a cancelled one.
 * Calendar ties an exception to its series only through the series' sync id,
 * so one occurrence of a series that never synced is refused; all
 * of a series is its own row, moved by `shiftMillis` and lasting
 * `lengthMillis`, and never to another day in its `EVENT_TIMEZONE`, where
 * its rule names its days. The account's sync tells guests; nothing here can
 * choose.
 * [shape] reads the event as the channel's `events` would, for a change made
 * elsewhere.
 */
class PhoneCalendarWriter(
    private val resolver: ContentResolver,
    private val shape: (Map<String, Any?>) -> Map<String, Any?>? = { null },
) {
    fun change(arguments: Map<String, Any?>): Map<String, Any?> = write(arguments, removes = false) { target ->
        val title = arguments["title"] as? String ?: return@write null
        val allDay = arguments["allDay"] as? Boolean ?: return@write null
        val location = arguments["location"] as? String
        if (target.all) {
            val series = target.series
            val shift = (arguments["shiftMillis"] as? Number)?.toLong() ?: return@write null
            val length = (arguments["lengthMillis"] as? Number)?.toLong() ?: return@write null
            if (!series.allDay && !sameDay(series.start, series.start + shift, series.timeZone)) return@write null
            val values = ContentValues().apply {
                put(Events.TITLE, title)
                put(Events.EVENT_LOCATION, location)
                for (column in arrayOf(Events.RRULE, Events.RDATE, Events.EXDATE, Events.EVENT_TIMEZONE)) {
                    put(column, series.raw[VERSION_COLUMNS.indexOf(column)])
                }
                put(Events.ALL_DAY, if (series.allDay) 1 else 0)
                put(Events.DTSTART, series.start + shift)
                putNull(Events.DTEND)
                put(Events.DURATION, duration(length, series.allDay))
            }
            return@write Write(update(series.id, values), series.id)
        }
        val values = whenValues(arguments, allDay, target.row) ?: return@write null
        values.put(Events.TITLE, title)
        values.put(Events.EVENT_LOCATION, location)
        if (target.plainOccurrence) {
            val length = values.getAsLong(Events.DTEND) - values.getAsLong(Events.DTSTART)
            values.remove(Events.DTEND)
            values.put(Events.DURATION, duration(length, allDay))
            values.put(Events.ORIGINAL_INSTANCE_TIME, target.occurrence)
            Write(insertException(target.series.id, values), null)
        } else {
            Write(update(target.row.id, values), target.row.id)
        }
    }

    fun delete(arguments: Map<String, Any?>): Map<String, Any?> = write(arguments, removes = true) { target ->
        when {
            target.all -> Write(
                ContentProviderOperation.newDelete(eventUri(target.series.id)).build(),
                null,
            )
            target.plainOccurrence -> Write(
                insertException(
                    target.series.id,
                    ContentValues().apply {
                        put(Events.ORIGINAL_INSTANCE_TIME, target.occurrence)
                        put(Events.STATUS, Events.STATUS_CANCELED)
                    },
                ),
                null,
            )
            target.row.original != null -> Write(
                update(target.row.id, ContentValues().apply { put(Events.STATUS, Events.STATUS_CANCELED) }),
                null,
            )
            else -> Write(ContentProviderOperation.newDelete(eventUri(target.row.id)).build(), null)
        }
    }

    /** One event row as read for a write: its version and what locks it. */
    private class Row(
        val id: Long,
        val raw: List<String?>,
        val version: String,
        val lock: String?,
        val repeats: Boolean,
        val original: Long?,
        val allDay: Boolean,
        val start: Long,
        val timeZone: String?,
        val synced: Boolean,
    )

    /**
     * What a write names: the row Dart read (an exception's own, or else the
     * series' or single event's), the series it belongs to, and for an
     * occurrence with no row of its own, the start the series gave it.
     */
    private class Target(val row: Row, val series: Row, val occurrence: Long?, val all: Boolean) {
        val plainOccurrence get() = row.repeats && row.original == null && occurrence != null
    }

    private class Write(val operation: ContentProviderOperation, val versionOf: Long?)

    private fun write(arguments: Map<String, Any?>, removes: Boolean, body: (Target) -> Write?): Map<String, Any?> {
        val id = (arguments["id"] as? String)?.toLongOrNull() ?: return mapOf("outcome" to "gone")
        val own = (arguments["occurrenceId"] as? String)?.toLongOrNull()
        return try {
            val row = read(own ?: id) ?: return mapOf("outcome" to "gone")
            val series = if (own != null && own != id) read(id) ?: return mapOf("outcome" to "gone") else row
            if (row.lock != null || series.lock != null) return mapOf("outcome" to "notAllowed")
            if (row.version != arguments["version"]) return changedElsewhere(arguments)
            val occurrence = (arguments["occurrenceMillis"] as? Number)?.toLong()
            val all = arguments["span"] == "all" && (series.repeats || own != null)
            val target = Target(row, series, occurrence, all)
            if (target.plainOccurrence && !all && !series.synced) return mapOf("outcome" to "refused")
            val write = body(target) ?: return mapOf("outcome" to "refused")
            val operations = arrayListOf(assertUnchanged(row))
            if (series !== row) operations += assertUnchanged(series)
            val at = operations.size
            operations += write.operation
            val results = resolver.applyBatch(CalendarContract.AUTHORITY, operations)
            if (removes) return mapOf("outcome" to "done")
            val written = write.versionOf ?: results[at].uri?.let { ContentUris.parseId(it) }
            mapOf("outcome" to "done", "version" to written?.let { read(it)?.version })
        } catch (error: OperationApplicationException) {
            changedElsewhere(arguments)
        } catch (error: SecurityException) {
            mapOf("outcome" to "needsPermission")
        } catch (error: RuntimeException) {
            mapOf("outcome" to "refused")
        }
    }

    private fun changedElsewhere(arguments: Map<String, Any?>): Map<String, Any?> {
        val event = try {
            shape(arguments)
        } catch (error: RuntimeException) {
            null
        }
        return mapOf("outcome" to "changedElsewhere", "event" to event)
    }

    private fun read(id: Long): Row? = resolver.query(eventUri(id), ROW_COLUMNS, null, null, null)?.use { row ->
        if (!row.moveToFirst() || row.getInt(DELETED_AT) != 0) return null
        val owner = row.text(OWNER_AT)
        val calendarLock = calendarLock(row.getInt(ACCESS_AT), owner)
        Row(
            id = id,
            raw = VERSION_COLUMNS.indices.map { if (row.isNull(it)) null else row.getString(it) },
            version = version(row, 0),
            lock = eventLock(calendarLock, row.text(ORGANIZER_AT), owner, row.getInt(GUESTS_MODIFY_AT) != 0),
            repeats = row.text(VERSION_COLUMNS.indexOf(Events.RRULE)) != null ||
                row.text(VERSION_COLUMNS.indexOf(Events.RDATE)) != null,
            original = if (row.isNull(ORIGINAL_AT)) null else row.getLong(ORIGINAL_AT),
            allDay = row.getInt(VERSION_COLUMNS.indexOf(Events.ALL_DAY)) != 0,
            start = row.getLong(VERSION_COLUMNS.indexOf(Events.DTSTART)),
            timeZone = row.text(VERSION_COLUMNS.indexOf(Events.EVENT_TIMEZONE)),
            synced = row.text(SYNC_ID_AT) != null,
        )
    }

    /** Fails the batch when [row] changed since it was read, or went. */
    private fun assertUnchanged(row: Row): ContentProviderOperation {
        val values = ContentValues()
        VERSION_COLUMNS.forEachIndexed { index, column ->
            val value = row.raw[index]
            if (value == null) values.putNull(column) else values.put(column, value)
        }
        values.put(Events.DELETED, 0)
        return ContentProviderOperation.newAssertQuery(eventUri(row.id))
            .withValues(values)
            .withExpectedCount(1)
            .build()
    }

    private fun update(id: Long, values: ContentValues): ContentProviderOperation =
        ContentProviderOperation.newUpdate(eventUri(id)).withValues(values).build()

    private fun insertException(seriesId: Long, values: ContentValues): ContentProviderOperation =
        ContentProviderOperation
            .newInsert(ContentUris.withAppendedId(Events.CONTENT_EXCEPTION_URI, seriesId))
            .withValues(values)
            .build()

    /**
     * When one event is: all day from `startDay` to the exclusive `endDay`,
     * kept at UTC midnights as Calendar keeps all-day events, or between two
     * instants in the zone it had, or the phone's when it was all day.
     */
    private fun whenValues(arguments: Map<String, Any?>, allDay: Boolean, row: Row): ContentValues? {
        val values = ContentValues()
        if (allDay) {
            val start = utcDay(arguments["startDay"]) ?: return null
            val end = utcDay(arguments["endDay"]) ?: return null
            values.put(Events.ALL_DAY, 1)
            values.put(Events.EVENT_TIMEZONE, "UTC")
            values.put(Events.DTSTART, start)
            values.put(Events.DTEND, end)
        } else {
            val start = (arguments["startMillis"] as? Number)?.toLong() ?: return null
            val end = (arguments["endMillis"] as? Number)?.toLong() ?: return null
            values.put(Events.ALL_DAY, 0)
            values.put(Events.DTSTART, start)
            values.put(Events.DTEND, end)
            if (row.allDay || row.timeZone == null) values.put(Events.EVENT_TIMEZONE, TimeZone.getDefault().id)
        }
        values.putNull(Events.DURATION)
        return values
    }

    /** [length] as the event table's DURATION, in whole days for all day. */
    private fun duration(length: Long, allDay: Boolean): String =
        if (allDay) "P${max(1, (length / DAY.toDouble()).roundToLong())}D" else "P${length / 1000}S"

    private fun Cursor.text(index: Int): String? =
        if (isNull(index)) null else getString(index)?.takeIf { it.isNotBlank() }

    companion object {
        private const val DAY = 86_400_000L

        /**
         * The columns an event's version is a digest of: everything a person
         * could change in it, on this phone or wherever it syncs from.
         * PhoneCalendar reads them through Instances, which carries the same
         * columns from the event's row.
         */
        val VERSION_COLUMNS = arrayOf(
            Events.TITLE,
            Events.DTSTART,
            Events.DTEND,
            Events.DURATION,
            Events.ALL_DAY,
            Events.EVENT_TIMEZONE,
            Events.EVENT_LOCATION,
            Events.DESCRIPTION,
            Events.STATUS,
            Events.RRULE,
            Events.RDATE,
            Events.EXDATE,
            Events.ORIGINAL_INSTANCE_TIME,
        )

        private val ROW_COLUMNS = VERSION_COLUMNS + arrayOf(
            Events.DELETED,
            Events.CALENDAR_ACCESS_LEVEL,
            Events.OWNER_ACCOUNT,
            Events.ORGANIZER,
            Events.GUESTS_CAN_MODIFY,
            Events.ORIGINAL_ID,
            Events._SYNC_ID,
        )
        private val DELETED_AT = VERSION_COLUMNS.size
        private val ACCESS_AT = DELETED_AT + 1
        private val OWNER_AT = DELETED_AT + 2
        private val ORGANIZER_AT = DELETED_AT + 3
        private val GUESTS_MODIFY_AT = DELETED_AT + 4
        private val ORIGINAL_AT = DELETED_AT + 5
        private val SYNC_ID_AT = DELETED_AT + 6

        /** The digest of [VERSION_COLUMNS], read from [cursor] from [first] on. */
        fun version(cursor: Cursor, first: Int): String {
            val text = VERSION_COLUMNS.indices.joinToString("\u001F") {
                if (cursor.isNull(first + it)) "" else cursor.getString(first + it)
            }
            val digest = MessageDigest.getInstance("SHA-256").digest(text.toByteArray())
            return digest.take(16).joinToString("") { "%02x".format(it) }
        }

        /**
         * Why nothing in a calendar can be changed from here, named as Dart's
         * CalendarLock (lib/calendar/calendar_model.dart), or null. A Google
         * account's holidays, birthdays and subscriptions sync in read only,
         * owned by the calendar's own address, as lib/calendar/google_calendar.dart
         * tells them apart.
         */
        fun calendarLock(accessLevel: Int, owner: String?): String? {
            if (accessLevel >= Calendars.CAL_ACCESS_CONTRIBUTOR) return null
            val address = owner?.lowercase() ?: return "readOnly"
            return when {
                address.endsWith("@group.v.calendar.google.com") &&
                    (address.contains("#holiday") || address.contains("#contacts")) -> "holidays"
                address.endsWith("@group.v.calendar.google.com") ||
                    address.endsWith("@import.calendar.google.com") -> "subscribed"
                else -> "readOnly"
            }
        }

        /**
         * Why an event can't be changed from here: its calendar's lock, or a
         * meeting someone else organizes whose guests may not change it.
         */
        fun eventLock(calendarLock: String?, organizer: String?, owner: String?, guestsCanModify: Boolean): String? {
            if (calendarLock != null) return calendarLock
            if (organizer == null || owner == null || guestsCanModify) return null
            return if (organizer.equals(owner, ignoreCase = true)) null else "organizer"
        }

        private fun eventUri(id: Long) = ContentUris.withAppendedId(Events.CONTENT_URI, id)

        /** Whether [a] and [b] fall on one day in [zone]; false for a zone Android doesn't know. */
        private fun sameDay(a: Long, b: Long, zone: String?): Boolean {
            val timeZone = TimeZone.getTimeZone(zone ?: return false)
            if (timeZone.id != zone) return false
            val day = { at: Long ->
                java.util.Calendar.getInstance(timeZone).run {
                    timeInMillis = at
                    get(java.util.Calendar.YEAR) * 1000 + get(java.util.Calendar.DAY_OF_YEAR)
                }
            }
            return day(a) == day(b)
        }

        /** `YYYY-MM-DD`'s UTC midnight. */
        private fun utcDay(value: Any?): Long? {
            val parts = (value as? String)?.split("-")?.mapNotNull { it.toIntOrNull() } ?: return null
            if (parts.size != 3) return null
            return java.util.Calendar.getInstance(TimeZone.getTimeZone("UTC")).run {
                clear()
                set(parts[0], parts[1] - 1, parts[2])
                timeInMillis
            }
        }
    }
}
