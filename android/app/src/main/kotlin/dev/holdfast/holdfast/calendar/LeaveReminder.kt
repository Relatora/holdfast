package dev.holdfast.holdfast.calendar

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.text.format.DateFormat
import androidx.core.app.NotificationCompat
import dev.holdfast.holdfast.MainActivity
import dev.holdfast.holdfast.R
import dev.holdfast.holdfast.harmless
import java.util.Date
import kotlin.concurrent.thread

/**
 * Says when it is time to leave for an appointment. Android wakes it for the
 * next one only, and it looks in the calendar again before it says anything:
 * what was cancelled or moved since then must not send anybody off.
 */
class LeaveReminder : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // Also after a restart, an update of the app, and when exact alarms
        // were allowed: Android has forgotten all alarms by then.
        val rest = goAsync()
        thread(name = "leave-reminder") {
            try {
                harmless("watching the calendar") { CalendarJob.plan(context) }
                harmless("reminding") { check(context, System.currentTimeMillis()) }
            } finally {
                rest.finish()
            }
        }
    }

    companion object {
        private const val CHANNEL = "leave"
        private const val DUE = "dev.holdfast.holdfast.LEAVE"

        /** Up to this long early where Android doesn't let an app be exact. */
        private const val SLACK = 10 * 60_000L

        /** Tells what is due, and has Android wake us for what comes after it. */
        @Synchronized
        fun check(context: Context, now: Long) {
            val store = LeaveStore(context)
            val alarms = context.getSystemService(AlarmManager::class.java)
            if (!store.on || !Appointments.mayRead(context)) return alarms.cancel(wake(context))
            val coming = Appointments.coming(context, now).associateBy { it.key }
            val slack = if (isExact(context)) 0 else SLACK
            store.ways = store.ways.filter { it.key in coming }.map { way ->
                if (way.told || !way.isKnown || way.reminder - slack > now) return@map way
                show(context, coming.getValue(way.key), way, now)
                way.copy(told = true)
            }
            val next = store.ways.filter { it.isKnown && !it.told }.minOfOrNull { it.reminder }
            when {
                next == null -> alarms.cancel(wake(context))
                slack == 0L -> alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, wake(context))
                else -> alarms.setWindow(AlarmManager.RTC_WAKEUP, next - slack, slack, wake(context))
            }
        }

        fun isExact(context: Context) = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            context.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()

        private fun wake(context: Context) = PendingIntent.getBroadcast(
            context, 0, Intent(context, LeaveReminder::class.java).setAction(DUE), PendingIntent.FLAG_IMMUTABLE,
        )

        internal fun words(appointment: Appointment, way: Way, now: Long, clock: (Long) -> String): Pair<String, String> {
            val what = appointment.title.ifEmpty { appointment.place }
            val title = if (way.leave > now + 60_000) "Leave by ${clock(way.leave)} for $what" else "Time to leave for $what"
            val how = if (way.by == "walk") "on foot" else "by car, traffic not counted"
            return title to "It starts at ${clock(appointment.begin)}. About ${way.minutes} min $how, from ${way.from} to ${appointment.place}."
        }

        private fun show(context: Context, appointment: Appointment, way: Way, now: Long) {
            val notices = context.getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                notices.createNotificationChannel(
                    NotificationChannel(CHANNEL, "Time to leave", NotificationManager.IMPORTANCE_HIGH).apply {
                        description = "Before appointments in your calendar that have an address."
                    },
                )
            }
            val clock = DateFormat.getTimeFormat(context)
            val (title, text) = words(appointment, way, now) { clock.format(Date(it)) }
            val name = appointment.title.ifEmpty { appointment.place }.replace('(', ' ').replace(')', ' ')
            val open = Intent(context, MainActivity::class.java).setAction(Intent.ACTION_VIEW)
                .setData(Uri.parse("geo:0,0?q=${way.lat},${way.lon}(${Uri.encode(name)})&mode=${if (way.by == "walk") "w" else "d"}"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            fun notice() = NotificationCompat.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_guiding)
                .setCategory(Notification.CATEGORY_REMINDER).setPriority(NotificationCompat.PRIORITY_HIGH)
            notices.notify(
                appointment.key,
                CHANNEL.hashCode(),
                notice().setContentTitle(title).setContentText(text)
                    .setStyle(NotificationCompat.BigTextStyle().bigText(text))
                    .setContentIntent(PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE))
                    .setAutoCancel(true)
                    // Over once it has begun.
                    .setTimeoutAfter((appointment.begin - now).coerceAtLeast(60_000))
                    // Where somebody is going is nothing for a locked screen.
                    .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                    .setPublicVersion(notice().setContentTitle("Time to leave soon").build())
                    .build(),
            )
        }
    }
}
