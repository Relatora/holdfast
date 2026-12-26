package dev.holdfast.holdfast.calendar

import android.Manifest
import android.app.AlarmManager
import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.app.job.JobScheduler
import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.provider.CalendarContract.Attendees
import android.provider.CalendarContract.Events
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowAlarmManager

/** Reminders to leave, against a calendar that is made up here. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class)
class CalendarTest {
    private val context = RuntimeEnvironment.getApplication()
    private val store = LeaveStore(context)
    private val alarms = shadowOf(context.getSystemService(AlarmManager::class.java))
    private val notices = shadowOf(context.getSystemService(NotificationManager::class.java))

    /** Ten in the morning, some day. */
    private val now = 1_800_000_000_000L
    private val hour = 60 * 60_000L

    /** Answers as Android's own does, with the columns in the order asked for. */
    class Calendar : ContentProvider() {
        override fun onCreate() = true
        override fun query(uri: Uri, columns: Array<String>?, where: String?, args: Array<String>?, order: String?): Cursor =
            MatrixCursor(columns).apply { rows.forEach { row -> addRow(columns!!.map { row[it] }) } }
        override fun getType(uri: Uri) = null
        override fun insert(uri: Uri, values: ContentValues?) = null
        override fun delete(uri: Uri, where: String?, args: Array<String>?) = 0
        override fun update(uri: Uri, values: ContentValues?, where: String?, args: Array<String>?) = 0
    }

    companion object {
        val rows = mutableListOf<Map<String, Any?>>()
    }

    private fun event(id: Int, title: String, place: String?, begin: Long, vararg more: Pair<String, Any?>) {
        rows += mapOf<String, Any?>(
            "event_id" to id, "title" to title, "eventLocation" to place, "begin" to begin,
            "allDay" to 0, "eventStatus" to Events.STATUS_CONFIRMED, "selfAttendeeStatus" to 0,
        ) + more
    }

    private fun way(a: Appointment, minutes: Int = 25) =
        Way(a.key, a.begin, 42.97, -82.4, minutes, "car", "home", workedOut = now)

    private fun coming() = Appointments.coming(context, now)

    @Before
    fun calendar() {
        rows.clear()
        Robolectric.setupContentProvider(Calendar::class.java, "com.android.calendar")
        shadowOf(context).grantPermissions(Manifest.permission.READ_CALENDAR)
        ShadowAlarmManager.setCanScheduleExactAlarms(true)
        store.on = true
    }

    @Test
    fun `only what somebody has to go to counts`() {
        event(1, "Dentist", "12 Main St, Sarnia", now + 3 * hour)
        event(1, "Dentist", "12 Main St, Sarnia", now + 3 * hour) // In two calendars.
        event(2, "Holiday", "Paris", now + hour, "allDay" to 1)
        event(3, "Off", "City Hall", now + hour, "eventStatus" to Events.STATUS_CANCELED)
        event(4, "Not me", "City Hall", now + hour, "selfAttendeeStatus" to Attendees.ATTENDEE_STATUS_DECLINED)
        event(5, "Call", "https://zoom.us/j/123", now + hour)
        event(6, "Call", "Microsoft Teams Meeting", now + hour)
        event(7, "Lunch", null, now + hour)
        event(8, "Going on", "City Hall", now - hour)
        assertEquals(listOf("Dentist"), coming().map { it.title })
        shadowOf(context).denyPermissions(Manifest.permission.READ_CALENDAR)
        assertEquals(emptyList<Appointment>(), coming())
    }

    @Test
    fun `the reminder comes a quarter of an hour before it is time to go, once`() {
        event(1, "Dentist", "12 Main St, Sarnia", now + 3 * hour)
        store.keep(coming().map { way(it) })
        LeaveReminder.check(context, now)
        val due = now + 3 * hour - 40 * 60_000
        assertEquals(due, alarms.peekNextScheduledAlarm()!!.triggerAtMs)
        assertEquals(0, notices.size())

        LeaveReminder.check(context, due)
        val notice = notices.allNotifications.single()
        assertTrue(shadowOf(notice).contentTitle.startsWith("Leave by "))
        assertTrue(shadowOf(notice).contentText.contains("About 25 min by car, traffic not counted, from home to 12 Main St"))
        assertEquals(Notification.VISIBILITY_PRIVATE, notice.visibility)
        assertEquals("Time to leave soon", shadowOf(notice.publicVersion).contentTitle)
        val link = shadowOf(notice.contentIntent).savedIntent.data.toString()
        assertEquals("geo:0,0?q=42.97,-82.4(Dentist)&mode=d", link)

        // Worked out once more, with a longer way: that is no second reminder.
        context.getSystemService(NotificationManager::class.java).cancelAll()
        store.keep(coming().map { way(it, minutes = 40) })
        LeaveReminder.check(context, due + 60_000)
        assertEquals(0, notices.size())
        assertNull(alarms.peekNextScheduledAlarm())
    }

    @Test
    fun `what was cancelled or moved sends nobody off`() {
        event(1, "Dentist", "12 Main St, Sarnia", now + 3 * hour)
        store.keep(coming().map { way(it) })
        rows.clear()
        event(1, "Dentist", "12 Main St, Sarnia", now + 5 * hour)
        LeaveReminder.check(context, now + 3 * hour - 40 * 60_000)
        assertEquals(0, notices.size())
        assertTrue("the new time has no way yet", CalendarJob.isWork(coming(), store.ways, now))
    }

    @Test
    fun `without leave to be exact it is early rather than late`() {
        ShadowAlarmManager.setCanScheduleExactAlarms(false)
        event(1, "Dentist", "12 Main St, Sarnia", now + 3 * hour)
        store.keep(coming().map { way(it) })
        LeaveReminder.check(context, now)
        assertEquals(now + 3 * hour - 50 * 60_000, alarms.peekNextScheduledAlarm()!!.triggerAtMs)
    }

    @Test
    fun `a place that no map knows is looked up once, not all day`() {
        event(1, "Dentist", "Somewhere", now + 3 * hour)
        assertTrue(CalendarJob.isWork(coming(), store.ways, now))
        store.keep(coming().map { way(it).copy(lat = null, lon = null) })
        assertFalse(CalendarJob.isWork(coming(), store.ways, now))
        LeaveReminder.check(context, now)
        assertNull(alarms.peekNextScheduledAlarm())
    }

    @Test
    fun `turned off, nothing is left of it`() {
        event(1, "Dentist", "12 Main St, Sarnia", now + 3 * hour)
        store.keep(coming().map { way(it) })
        LeaveReminder.check(context, now)
        CalendarJob.plan(context)
        val jobs = context.getSystemService(JobScheduler::class.java)
        assertEquals(2, jobs.allPendingJobs.size)
        store.on = false
        LeaveReminder.check(context, now)
        CalendarJob.plan(context)
        assertNull(alarms.peekNextScheduledAlarm())
        assertEquals(0, jobs.allPendingJobs.size)
        assertEquals(emptyList<Way>(), store.ways)
    }

    @Test
    fun `what was worked out while it was switched off is not kept`() {
        event(1, "Dentist", "12 Main St, Sarnia", now + 3 * hour)
        val ways = coming().map { way(it) }
        store.on = false
        store.keep(ways)
        assertEquals(emptyList<Way>(), store.ways)
    }

    @Test
    fun `when it is late, it says so`() {
        event(1, "", "12 Main St, Sarnia", now + hour / 2)
        val a = coming().single()
        val (title, text) = LeaveReminder.words(a, way(a, minutes = 40), now) { "10:30" }
        assertEquals("Time to leave for 12 Main St, Sarnia", title)
        assertTrue(text.startsWith("It starts at 10:30."))
    }
}
