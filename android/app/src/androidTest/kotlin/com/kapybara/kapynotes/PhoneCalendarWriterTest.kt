package com.kapybara.kapynotes

import android.Manifest
import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.net.Uri
import android.provider.CalendarContract
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Events
import android.provider.CalendarContract.Instances
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.UUID

/**
 * PhoneCalendarWriter against a scratch calendar of the phone's own, made for
 * each test in a local account and removed after it, so no real calendar is
 * ever written to. Versions are read through Instances, as PhoneCalendar
 * reads them for Dart, so each write also proves the two digests agree.
 */
class PhoneCalendarWriterTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext
    private val resolver: ContentResolver = app.contentResolver
    private val writer = PhoneCalendarWriter(resolver)
    private var calendar = 0L
    private val hour = 3_600_000L
    private val day = 24 * hour
    private val base = (System.currentTimeMillis() / day + 400) * day + 9 * hour

    @Before
    fun scratch() {
        for (permission in listOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR)) {
            instrumentation.uiAutomation.grantRuntimePermission(app.packageName, permission)
        }
        removeScratch()
        calendar = scratchCalendar(Calendars.CAL_ACCESS_OWNER)
    }

    @After
    fun removeScratch() {
        resolver.delete(
            asSync(Calendars.CONTENT_URI),
            "${Calendars.ACCOUNT_NAME} = ? AND ${Calendars.ACCOUNT_TYPE} = ?",
            arrayOf(ACCOUNT, CalendarContract.ACCOUNT_TYPE_LOCAL),
        )
    }

    @Test
    fun locks() {
        assertNull(PhoneCalendarWriter.calendarLock(Calendars.CAL_ACCESS_OWNER, "me@example.com"))
        assertNull(PhoneCalendarWriter.calendarLock(Calendars.CAL_ACCESS_CONTRIBUTOR, null))
        assertEquals("readOnly", PhoneCalendarWriter.calendarLock(Calendars.CAL_ACCESS_READ, "team@example.com"))
        assertEquals(
            "holidays",
            PhoneCalendarWriter.calendarLock(
                Calendars.CAL_ACCESS_READ,
                "en.indian#holiday@group.v.calendar.google.com",
            ),
        )
        assertEquals(
            "holidays",
            PhoneCalendarWriter.calendarLock(Calendars.CAL_ACCESS_READ, "addressbook#contacts@group.v.calendar.google.com"),
        )
        assertEquals(
            "subscribed",
            PhoneCalendarWriter.calendarLock(Calendars.CAL_ACCESS_READ, "abc@import.calendar.google.com"),
        )
        assertEquals("organizer", PhoneCalendarWriter.eventLock(null, "priya@example.com", "me@example.com", false))
        assertNull(PhoneCalendarWriter.eventLock(null, "priya@example.com", "me@example.com", true))
        assertNull(PhoneCalendarWriter.eventLock(null, "Me@Example.com", "me@example.com", false))
        assertEquals("readOnly", PhoneCalendarWriter.eventLock("readOnly", "me@example.com", "me@example.com", true))
    }

    @Test
    fun changesOneEvent() {
        val start = base
        val id = event("Standup", start, start + hour)
        val read = only(start)
        val answer = writer.change(
            target(id, read) + timed("Standup moved", start + 2 * hour, start + 3 * hour, "Room 4"),
        )
        assertEquals("done", answer["outcome"])
        assertTrue(instances(start - hour, start + hour).none { it.begin == start })
        val now = only(start + 2 * hour)
        assertEquals("Standup moved", now.title)
        assertEquals(start + 2 * hour, now.begin)
        assertEquals(start + 3 * hour, now.end)
        assertEquals(now.version, answer["version"])
        assertNotEquals(read.version, now.version)
    }

    @Test
    fun changesToAllDay() {
        val start = base + 40 * day
        val id = event("Offsite", start, start + hour)
        val answer = writer.change(
            target(id, only(start)) + mapOf(
                "title" to "Offsite",
                "allDay" to true,
                "startDay" to dayText(start),
                "endDay" to dayText(start + 2 * day),
            ),
        )
        assertEquals("done", answer["outcome"])
        val now = instances(start - 2 * day, start + 4 * day).single()
        assertTrue(now.allDay)
        assertEquals(start / day * day, now.begin)
        assertEquals(start / day * day + 2 * day, now.end)
    }

    @Test
    fun neverOverwritesAChangeMadeElsewhere() {
        val start = base + 80 * day
        val id = event("Review", start, start + hour)
        val read = only(start)
        update(id, ContentValues().apply { put(Events.TITLE, "Review, renamed elsewhere") })
        val answer = writer.change(target(id, read) + timed("Review from here", start, start + hour))
        assertEquals("changedElsewhere", answer["outcome"])
        assertEquals("Review, renamed elsewhere", only(start).title)
    }

    @Test
    fun neverDeletesOverAChangeMadeElsewhere() {
        val start = base + 120 * day
        val id = event("Lunch", start, start + hour)
        val read = only(start)
        update(id, ContentValues().apply { put(Events.EVENT_LOCATION, "Somewhere new") })
        assertEquals("changedElsewhere", writer.delete(target(id, read))["outcome"])
        assertEquals("Lunch", only(start).title)
    }

    @Test
    fun saysWhenTheEventIsGone() {
        val start = base + 160 * day
        val id = event("Call", start, start + hour)
        val read = only(start)
        resolver.delete(asSync(ContentUris.withAppendedId(Events.CONTENT_URI, id)), null, null)
        assertEquals("gone", writer.change(target(id, read) + timed("Call", start, start + hour))["outcome"])
        assertEquals("gone", writer.delete(target(id, read))["outcome"])
    }

    @Test
    fun deletesOneEvent() {
        val start = base + 200 * day
        val id = event("Dentist", start, start + hour)
        val answer = writer.delete(target(id, only(start)))
        assertEquals("done", answer["outcome"])
        assertNull(answer["version"])
        assertTrue(instances(start - day, start + day).isEmpty())
    }

    @Test
    fun refusesAReadOnlyCalendar() {
        val readOnly = scratchCalendar(Calendars.CAL_ACCESS_READ)
        val start = base + 240 * day
        val id = event("Holiday", start, start + hour, readOnly)
        val read = only(start, readOnly)
        assertEquals("notAllowed", writer.change(target(id, read, into = readOnly) + timed("Mine", start, start + hour))["outcome"])
        assertEquals("notAllowed", writer.delete(target(id, read, into = readOnly))["outcome"])
        assertEquals("Holiday", only(start, readOnly).title)
    }

    @Test
    fun changesOneOfASeries() {
        val start = base + 280 * day
        val series = series("Gym", start)
        val third = only(start + 2 * day)
        val answer = writer.change(
            target(series, third, "one") + timed("Gym, later", start + 2 * day + hour, start + 2 * day + 2 * hour),
        )
        assertEquals("done", answer["outcome"])
        val all = instances(start - day, start + 6 * day)
        assertEquals(5, all.size)
        val moved = all.single { it.title == "Gym, later" }
        assertEquals(start + 2 * day + hour, moved.begin)
        assertEquals(series.toString(), moved.originalId)
        assertEquals(moved.version, answer["version"])
        assertEquals(4, all.count { it.title == "Gym" && (it.begin - start) % day == 0L })

        val again = writer.change(
            target(series, moved, "one") + timed("Gym, later still", moved.begin + hour, moved.end + hour),
        )
        assertEquals("done", again["outcome"])
        assertEquals("Gym, later still", instances(start - day, start + 6 * day).single { it.id == moved.id }.title)
    }

    @Test
    fun changesAllOfASeries() {
        val start = base + 320 * day
        val series = series("Sync", start)
        val second = only(start + day)
        val answer = writer.change(
            target(series, second, "all") + timed("Weekly sync", start + day + hour, start + day + 3 * hour) +
                mapOf("shiftMillis" to hour, "lengthMillis" to 2 * hour),
        )
        assertEquals("done", answer["outcome"])
        val all = instances(start - day, start + 6 * day)
        assertEquals(5, all.size)
        for ((index, each) in all.withIndex()) {
            assertEquals("Weekly sync", each.title)
            assertEquals(start + index * day + hour, each.begin)
            assertEquals(start + index * day + 3 * hour, each.end)
        }
        assertEquals(all.first().version, answer["version"])
    }

    /**
     * A daily 22:30 in New York is the next day in UTC: all of it moves
     * within its own day there, never onto the next, whatever the phone's
     * own zone.
     */
    @Test
    fun keepsAllOfASeriesOnItsDayInItsOwnZone() {
        val newYork = java.util.TimeZone.getTimeZone("America/New_York")
        val first = java.util.Calendar.getInstance(newYork).apply {
            timeInMillis = base + 340 * day
            set(java.util.Calendar.HOUR_OF_DAY, 22)
            set(java.util.Calendar.MINUTE, 30)
            set(java.util.Calendar.SECOND, 0)
            set(java.util.Calendar.MILLISECOND, 0)
        }
        fun on(days: Int): Long = (first.clone() as java.util.Calendar).run {
            add(java.util.Calendar.DAY_OF_MONTH, days)
            timeInMillis
        }
        val start = on(0)
        val series = series("Late call", start, zone = "America/New_York")
        val second = only(on(1))
        val minutes = 60_000L
        val midnight = writer.change(
            target(series, second, "all") +
                timed("Late call moved", second.begin + 90 * minutes, second.end + 90 * minutes) +
                mapOf("shiftMillis" to 90 * minutes, "lengthMillis" to hour),
        )
        assertEquals("refused", midnight["outcome"])
        val kept = instances(start - day, start + 6 * day)
        assertEquals((0 until 5).map(::on), kept.map { it.begin })
        assertTrue(kept.all { it.title == "Late call" })

        val earlier = writer.change(
            target(series, second, "all") +
                timed("Late call earlier", second.begin - 4 * hour, second.end - 4 * hour) +
                mapOf("shiftMillis" to -4 * hour, "lengthMillis" to hour),
        )
        assertEquals("done", earlier["outcome"])
        val all = instances(start - day, start + 6 * day)
        assertEquals((0 until 5).map { on(it) - 4 * hour }, all.map { it.begin })
        assertTrue(all.all { it.title == "Late call earlier" })
    }

    @Test
    fun deletesOneOfASeries() {
        val start = base + 360 * day
        val series = series("Walk", start)
        val answer = writer.delete(target(series, only(start + 3 * day), "one"))
        assertEquals("done", answer["outcome"])
        val left = instances(start - day, start + 6 * day).filter { it.status != Events.STATUS_CANCELED }
        assertEquals(4, left.size)
        assertTrue(left.none { it.begin == start + 3 * day })
    }

    @Test
    fun refusesOneOfASeriesThatNeverSynced() {
        val start = base + 380 * day
        val series = series("Swim", start, unsynced = true)
        val third = only(start + 2 * day)
        assertEquals(
            "refused",
            writer.change(target(series, third, "one") + timed("Swim, later", start + 2 * day + hour, start + 2 * day + 2 * hour))["outcome"],
        )
        assertEquals("refused", writer.delete(target(series, third, "one"))["outcome"])
        val all = instances(start - day, start + 6 * day)
        assertEquals(5, all.size)
        assertTrue(all.all { it.title == "Swim" && it.id == series })
    }

    @Test
    fun deletesAllOfASeries() {
        val start = base + 400 * day
        val series = series("Reading", start)
        assertEquals("done", writer.delete(target(series, only(start + day), "all"))["outcome"])
        assertTrue(instances(start - day, start + 6 * day).isEmpty())
    }

    private class Instance(
        val id: Long,
        val begin: Long,
        val end: Long,
        val originalId: String?,
        val allDay: Boolean,
        val title: String?,
        val status: Int?,
        val version: String,
    ) {
        val repeats get() = originalId != null || rule != null
        var rule: String? = null
    }

    private fun scratchCalendar(access: Int): Long {
        val values = ContentValues().apply {
            put(Calendars.ACCOUNT_NAME, ACCOUNT)
            put(Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
            put(Calendars.NAME, "$ACCOUNT ${UUID.randomUUID().toString().take(8)}")
            put(Calendars.CALENDAR_DISPLAY_NAME, ACCOUNT)
            put(Calendars.CALENDAR_COLOR, 0xFF3366CC.toInt())
            put(Calendars.CALENDAR_ACCESS_LEVEL, access)
            put(Calendars.OWNER_ACCOUNT, "writer-check@example.com")
            put(Calendars.VISIBLE, 1)
            put(Calendars.SYNC_EVENTS, 1)
            put(Calendars.CALENDAR_TIME_ZONE, "UTC")
        }
        return ContentUris.parseId(resolver.insert(asSync(Calendars.CONTENT_URI), values)!!)
    }

    private fun event(title: String, start: Long, end: Long, into: Long = calendar): Long = insert(
        ContentValues().apply {
            put(Events.CALENDAR_ID, into)
            put(Events.TITLE, title)
            put(Events.DTSTART, start)
            put(Events.DTEND, end)
            put(Events.EVENT_TIMEZONE, "UTC")
        },
    )

    /**
     * Five daily occurrences of an hour each, from [start], with the sync id
     * an account's sync gives a series unless it is [unsynced].
     */
    private fun series(title: String, start: Long, unsynced: Boolean = false, zone: String = "UTC"): Long = insert(
        ContentValues().apply {
            put(Events.CALENDAR_ID, calendar)
            put(Events.TITLE, title)
            put(Events.DTSTART, start)
            put(Events.DURATION, "PT1H")
            put(Events.RRULE, "FREQ=DAILY;COUNT=5")
            if (!unsynced) put(Events._SYNC_ID, "series-${UUID.randomUUID()}")
            put(Events.EVENT_TIMEZONE, zone)
        },
    )

    private fun insert(values: ContentValues): Long =
        ContentUris.parseId(resolver.insert(asSync(Events.CONTENT_URI), values)!!)

    /** A change made elsewhere: the account's sync writing the row. */
    private fun update(id: Long, values: ContentValues) {
        assertEquals(1, resolver.update(asSync(ContentUris.withAppendedId(Events.CONTENT_URI, id)), values, null, null))
    }

    /** What lib/calendar/device_calendar.dart's DeviceCalendarWriter names, from what Dart read. */
    private fun target(series: Long, read: Instance, span: String = "one", into: Long = calendar): Map<String, Any?> = mapOf(
        "calendar" to into.toString(),
        "id" to series.toString(),
        "occurrenceId" to if (read.originalId == null) null else read.id.toString(),
        "occurrenceMillis" to if (read.repeats) read.begin else null,
        "atMillis" to read.begin,
        "version" to read.version,
        "span" to span,
    )

    private fun timed(title: String, start: Long, end: Long, location: String? = null): Map<String, Any?> = mapOf(
        "title" to title,
        "location" to location,
        "allDay" to false,
        "startMillis" to start,
        "endMillis" to end,
        "shiftMillis" to 0L,
        "lengthMillis" to end - start,
    )

    private fun only(at: Long, from: Long = calendar): Instance =
        instances(at - hour, at + hour, from).single { it.begin == at }

    private fun instances(start: Long, end: Long, from: Long = calendar): List<Instance> {
        val uri = Instances.CONTENT_URI.buildUpon().also {
            ContentUris.appendId(it, start)
            ContentUris.appendId(it, end)
        }.build()
        val projection = arrayOf(
            Instances.EVENT_ID,
            Instances.BEGIN,
            Instances.END,
            Instances.ORIGINAL_ID,
            Instances.ALL_DAY,
            Instances.TITLE,
            Instances.STATUS,
            *PhoneCalendarWriter.VERSION_COLUMNS,
        )
        val found = mutableListOf<Instance>()
        resolver.query(uri, projection, "${Instances.CALENDAR_ID} = ?", arrayOf(from.toString()), Instances.BEGIN)
            ?.use { row ->
                while (row.moveToNext()) {
                    found += Instance(
                        id = row.getLong(0),
                        begin = row.getLong(1),
                        end = row.getLong(2),
                        originalId = if (row.isNull(3)) null else row.getString(3),
                        allDay = row.getInt(4) != 0,
                        title = row.getString(5),
                        status = if (row.isNull(6)) null else row.getInt(6),
                        version = PhoneCalendarWriter.version(row, 7),
                    ).apply { rule = row.getString(7 + PhoneCalendarWriter.VERSION_COLUMNS.indexOf(Events.RRULE)) }
                }
            }
        return found
    }

    private fun dayText(at: Long): String {
        val utc = java.util.Calendar.getInstance(java.util.TimeZone.getTimeZone("UTC")).apply { timeInMillis = at }
        return "%04d-%02d-%02d".format(
            utc.get(java.util.Calendar.YEAR),
            utc.get(java.util.Calendar.MONTH) + 1,
            utc.get(java.util.Calendar.DAY_OF_MONTH),
        )
    }

    private fun asSync(uri: Uri): Uri = uri.buildUpon()
        .appendQueryParameter(CalendarContract.CALLER_IS_SYNCADAPTER, "true")
        .appendQueryParameter(Calendars.ACCOUNT_NAME, ACCOUNT)
        .appendQueryParameter(Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
        .build()

    private companion object {
        const val ACCOUNT = "Kapy Notes writer check"
    }
}
