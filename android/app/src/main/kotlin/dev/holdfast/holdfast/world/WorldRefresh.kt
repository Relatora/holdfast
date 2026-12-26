package dev.holdfast.holdfast.world

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.util.Log
import dev.holdfast.holdfast.harmless
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

/**
 * Asks the server for the world about every half hour, while there is a
 * widget to show it and the app itself isn't running. Android picks the
 * moment, and does it together with what other apps have to do.
 */
class WorldRefresh : JobService() {
    override fun onStartJob(job: JobParameters): Boolean {
        thread(name = "world-watch") {
            fetch(this)
            // Drawn again even without an answer: how old the picture is, is
            // the one thing that is always new.
            WorldWatch.draw(this)
            jobFinished(job, false)
        }
        return true
    }

    /** Too late to stop: it ends by itself within [PATIENCE], and the next one is not far off. */
    override fun onStopJob(job: JobParameters) = false

    companion object {
        private const val REGULAR = 7301
        private const val NOW = 7302
        private const val EVERY = 30 * 60_000L
        private const val PATIENCE = 15_000

        /** Far more than the world has ever been. */
        private const val MOST = 4_000_000

        /** Every half hour from now on, and once right away. */
        fun start(context: Context) = harmless("planning the next check") {
            val jobs = context.getSystemService(JobScheduler::class.java)
            if (jobs.getPendingJob(REGULAR) == null) {
                jobs.schedule(JobInfo.Builder(REGULAR, name(context)).setPeriodic(EVERY).build())
            }
            jobs.schedule(
                JobInfo.Builder(NOW, name(context)).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).build(),
            )
        }

        fun stop(context: Context) = harmless("ending the checks") {
            context.getSystemService(JobScheduler::class.java).run {
                cancel(REGULAR)
                cancel(NOW)
            }
        }

        private fun name(context: Context) = ComponentName(context, WorldRefresh::class.java)

        internal fun fetch(context: Context, server: String = WorldStore(context).server) = harmless("checking the world") {
            val store = WorldStore(context)
            if (!store.online) return@harmless
            try {
                val link = URL("$server/v1/world").openConnection() as HttpURLConnection
                try {
                    link.connectTimeout = PATIENCE
                    link.readTimeout = PATIENCE
                    link.setRequestProperty("User-Agent", "holdfast-app")
                    if (link.responseCode != 200) throw IOException("HTTP ${link.responseCode}")
                    val text = link.inputStream.use { it.readAtMost(MOST) }.decodeToString()
                    if (!store.keep(text)) Log.w("WorldWatch", "An answer that can't be used")
                } finally {
                    link.disconnect()
                }
            } catch (e: IOException) {
                Log.i("WorldWatch", "No new picture of the world: $e")
            }
        }

        private fun java.io.InputStream.readAtMost(most: Int): ByteArray {
            val all = java.io.ByteArrayOutputStream()
            val part = ByteArray(16_384)
            while (true) {
                val n = read(part)
                if (n < 0) return all.toByteArray()
                all.write(part, 0, n)
                if (all.size() > most) throw IOException("More than $most bytes")
            }
        }
    }
}
