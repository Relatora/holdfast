package dev.holdfast.holdfast.calendar

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import dev.holdfast.holdfast.harmless
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * `holdfast/calendar`, for lib/calendar/calendar_trips.dart: it gets the
 * appointments from here, and gives back the way to each. Main thread only,
 * but for reading the calendar.
 */
internal object CalendarChannel {
    private const val ASKED = 7400
    private val work = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var answer: MethodChannel.Result? = null
    private val waiting = mutableListOf<Runnable>()

    /** The app's window, while there is one: only that can ask for permission. */
    var window: Activity? = null

    fun attach(context: Context, messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "holdfast/calendar").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "state" -> result.success(state(context))
                    "turnOn" -> turnOn(context, result)
                    "turnOff" -> {
                        LeaveStore(context).on = false
                        started(context)
                        result.success(state(context))
                    }
                    "appointments" -> work.execute {
                        var all = emptyList<Appointment>()
                        harmless("reading the calendar") { all = Appointments.coming(context, System.currentTimeMillis()) }
                        val answer = all.map { mapOf("key" to it.key, "title" to it.title, "place" to it.place, "begin" to it.begin) }
                        main.post { result.success(answer) }
                    }
                    "planned" -> {
                        val ways = (call.arguments as List<*>).map { read(it as Map<*, *>) }
                        work.execute {
                            harmless("planning the reminders") {
                                LeaveStore(context).keep(ways)
                                LeaveReminder.check(context, System.currentTimeMillis())
                            }
                            main.post {
                                result.success(null)
                                waiting.toList().forEach(Runnable::run)
                            }
                        }
                    }
                    "allowExact" -> result.success(open(exactSettings(context)))
                    "openSettings" -> result.success(
                        open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))),
                    )
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        answer = null
    }

    /** The calendar changed: the app, if it was running already, should look again. */
    fun look() = channel?.invokeMethod("look", null)

    fun whenPlanned(then: Runnable) = waiting.plusAssign(then)
    fun forget(then: Runnable) = waiting.minusAssign(then)

    private fun state(context: Context) = mapOf(
        "on" to (LeaveStore(context).on && Appointments.mayRead(context)),
        "exact" to LeaveReminder.isExact(context),
    )

    private fun turnOn(context: Context, result: MethodChannel.Result) {
        if (Appointments.mayRead(context)) {
            LeaveStore(context).on = true
            started(context)
            return result.success(state(context))
        }
        val window = window ?: return result.success(state(context))
        answer?.success(state(context))
        answer = result
        window.requestPermissions(arrayOf(Manifest.permission.READ_CALENDAR), ASKED)
    }

    /** What somebody answered to Android's question. */
    fun answered(context: Context, code: Int) {
        if (code != ASKED) return
        val result = answer ?: return
        answer = null
        if (Appointments.mayRead(context)) turnOn(context, result) else result.success(state(context))
    }

    private fun started(context: Context) {
        harmless("watching the calendar") { CalendarJob.plan(context) }
        work.execute { harmless("planning the reminders") { LeaveReminder.check(context, System.currentTimeMillis()) } }
    }

    private fun exactSettings(context: Context) = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) null else
        Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.fromParts("package", context.packageName, null))

    private fun open(intent: Intent?): Boolean {
        val window = window
        if (intent == null || window == null || intent.resolveActivity(window.packageManager) == null) return false
        window.startActivity(intent)
        return true
    }

    private fun read(way: Map<*, *>) = Way(
        key = way["key"] as String,
        begin = (way["begin"] as Number).toLong(),
        lat = (way["lat"] as Number?)?.toDouble(),
        lon = (way["lon"] as Number?)?.toDouble(),
        minutes = (way["minutes"] as Number?)?.toInt() ?: 0,
        by = way["by"] as String? ?: "",
        from = way["from"] as String? ?: "",
        workedOut = System.currentTimeMillis(),
    )
}
