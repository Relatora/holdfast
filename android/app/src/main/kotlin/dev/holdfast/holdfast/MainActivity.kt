package dev.holdfast.holdfast

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import dev.holdfast.holdfast.calendar.CalendarChannel
import dev.holdfast.holdfast.home.ShortcutWidget
import dev.holdfast.holdfast.world.WorldChannel
import dev.holdfast.holdfast.world.WorldWatch
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Holdfast on the phone's screen: a window onto the app in [EngineKeeper]. */
class MainActivity : FlutterActivity() {
    private var screen: MethodChannel? = null
    private var links: MethodChannel? = null
    private var world: MethodChannel? = null

    /** A place another app opened Holdfast with, until the app has taken it. */
    private var link: String? = null

    /** An event tapped in the World watch widget, until the app has taken it. */
    private var event: Map<String, String>? = null

    /** And a button pressed in one of the others. */
    private var button: Map<String, String>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        CalendarChannel.window = this
        // Android 12+ fades its splash out over Flutter's first frame, which
        // flickers. The intro's first frame matches the splash (slate, the
        // mark), so just remove it.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { view -> view.remove() }
        }
        // Not again when the window is made anew, or comes back out of the
        // list of recent apps.
        val old = savedInstanceState != null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (!old) {
            link = placeIn(intent)
            event = eventIn(intent)
            button = ShortcutWidget.pressed(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        link = placeIn(intent) ?: link
        event = eventIn(intent) ?: event
        button = ShortcutWidget.pressed(intent) ?: button
    }

    private fun placeIn(intent: Intent) = intent.data?.takeIf { it.scheme == "geo" || it.scheme == "geo.offline" }?.toString()

    private fun eventIn(intent: Intent): Map<String, String>? {
        if (intent.action != WorldWatch.EVENT) return null
        return mapOf(
            "id" to (intent.getStringExtra("id") ?: return null),
            "kind" to (intent.getStringExtra("kind") ?: return null),
        )
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine = EngineKeeper.hold(context, this)

    /** A car may still need it: [EngineKeeper] knows when nobody does. */
    override fun shouldDestroyEngineWithHost() = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // `holdfast/screen`, `keepOn(bool)`: the screen stays on while
        // turn-by-turn guidance runs, as it would in a car mount.
        screen = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "holdfast/screen").apply {
            setMethodCallHandler { call, result ->
                if (call.method != "keepOn") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (call.arguments == true) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                result.success(null)
            }
        }
        // `holdfast/links`, `take()`: asked for whenever the app comes up.
        links = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "holdfast/links").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "take") result.success(link.also { link = null }) else result.notImplemented()
            }
        }
        world = WorldChannel.open(
            this,
            flutterEngine.dartExecutor.binaryMessenger,
            take = { event.also { event = null } },
            pressed = { button.also { button = null } },
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        screen?.setMethodCallHandler(null)
        screen = null
        links?.setMethodCallHandler(null)
        links = null
        world?.setMethodCallHandler(null)
        world = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, answers: IntArray) {
        super.onRequestPermissionsResult(code, permissions, answers)
        CalendarChannel.answered(applicationContext, code)
    }

    override fun onDestroy() {
        super.onDestroy()
        if (CalendarChannel.window === this) CalendarChannel.window = null
        EngineKeeper.release(this)
    }
}
