package dev.holdfast.holdfast

import android.content.Context
import dev.holdfast.holdfast.calendar.CalendarChannel
import dev.holdfast.holdfast.car.CarLink
import dev.holdfast.holdfast.net.Connection
import dev.holdfast.holdfast.voice.Voice
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * The running app, which the phone's screen and the car's screen share, and
 * the calendar's reminders for the minute they need it (CalendarJob).
 *
 * Whichever comes first starts it, and it runs for as long as either is
 * there. So a car can start Holdfast with the phone locked in a pocket, and
 * closing it on the phone doesn't end the trip in the car. While only the
 * car is there nothing of the phone's screens is built: lib/main.dart waits
 * for somebody to look.
 *
 * Main thread only.
 */
object EngineKeeper {
    private val holders = mutableListOf<Any>()
    private var engine: FlutterEngine? = null
    private var voice: Voice? = null

    /** The app, started if it wasn't, and kept until [holder] lets it go. */
    fun hold(context: Context, holder: Any): FlutterEngine {
        if (holders.none { it === holder }) holders += holder
        return engine ?: start(context.applicationContext).also { engine = it }
    }

    fun release(holder: Any) {
        holders.removeAll { it === holder }
        if (holders.isNotEmpty()) return
        CarLink.detach()
        CalendarChannel.detach()
        voice?.close()
        voice = null
        engine?.destroy()
        engine = null
    }

    private fun start(context: Context): FlutterEngine {
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(context)
        loader.ensureInitializationComplete(context, null)
        val engine = FlutterEngine(context)
        val messenger = engine.dartExecutor.binaryMessenger
        // Before the app runs: it speaks to these as it starts.
        CarLink.attach(messenger)
        CalendarChannel.attach(context, messenger)
        voice = Voice(context, messenger)
        CellTowers(context, messenger)
        Connection.attach(context, messenger)
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        return engine
    }
}
