package dev.holdfast.holdfast.calendar

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract
import dev.holdfast.holdfast.EngineKeeper
import dev.holdfast.holdfast.harmless
import kotlin.concurrent.thread

/**
 * Has the way to new appointments worked out while nobody looks at the app:
 * soon after the calendar changed, and a few times a day for those that come
 * into reach. Finding addresses and roads is the app's own work, so it is
 * started for that, without a screen, and only when there is something new.
 */
class CalendarJob : JobService() {
    private val main = Handler(Looper.getMainLooper())
    private var working: JobParameters? = null
    private val done = Runnable { finish(again = false) }

    override fun onStartJob(job: JobParameters): Boolean {
        working?.let { jobFinished(it, false) }
        working = job
        thread(name = "calendar") {
            val now = System.currentTimeMillis()
            var work = false
            harmless("reading the calendar") {
                LeaveReminder.check(this, now)
                work = isWork(Appointments.coming(this, now), LeaveStore(this).ways, now)
            }
            main.post { if (working == null) Unit else if (work) ask() else finish(again = false) }
        }
        return true
    }

    private fun ask() {
        main.postDelayed(done, PATIENCE)
        CalendarChannel.whenPlanned(done)
        EngineKeeper.hold(this, this)
        CalendarChannel.look()
    }

    override fun onStopJob(job: JobParameters): Boolean {
        working = null
        finish(again = false)
        return true
    }

    override fun onDestroy() {
        finish(again = false)
        super.onDestroy()
    }

    private fun finish(again: Boolean) {
        main.removeCallbacks(done)
        CalendarChannel.forget(done)
        EngineKeeper.release(this)
        val job = working ?: return
        working = null
        // Android watches a calendar once each time it is asked to.
        harmless("watching the calendar") { plan(this) }
        jobFinished(job, again)
    }

    companion object {
        private const val CHANGED = 7401
        private const val REGULAR = 7402
        private const val EVERY = 6 * 60 * 60_000L
        private const val PATIENCE = 90_000L

        /** Where somebody is by now may be somewhere else than this long ago. */
        private const val STALE = 12 * 60 * 60_000L

        internal fun isWork(coming: List<Appointment>, ways: List<Way>, now: Long): Boolean {
            val known = ways.associateBy { it.key }
            return coming.any { a -> known[a.key].let { it == null || (!it.told && now - it.workedOut > STALE) } }
        }

        /** From now on, or not any more. */
        fun plan(context: Context) {
            val jobs = context.getSystemService(JobScheduler::class.java)
            if (!LeaveStore(context).on || !Appointments.mayRead(context)) {
                jobs.cancel(CHANGED)
                jobs.cancel(REGULAR)
                return
            }
            val name = ComponentName(context, CalendarJob::class.java)
            val all = JobInfo.TriggerContentUri(
                CalendarContract.CONTENT_URI, JobInfo.TriggerContentUri.FLAG_NOTIFY_FOR_DESCENDANTS,
            )
            jobs.schedule(
                JobInfo.Builder(CHANGED, name).addTriggerContentUri(all)
                    .setTriggerContentUpdateDelay(5_000).setTriggerContentMaxDelay(60_000).build(),
            )
            if (jobs.getPendingJob(REGULAR) == null) {
                jobs.schedule(JobInfo.Builder(REGULAR, name).setPeriodic(EVERY).build())
            }
        }
    }
}
