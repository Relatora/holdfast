package dev.holdfast.holdfast

import android.content.Context
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Holdfast on the phone's screen: a window onto the app in [EngineKeeper]. */
class MainActivity : FlutterActivity() {
    private var screen: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Android 12+ fades its splash out over Flutter's first frame, which
        // flickers. The intro's first frame matches the splash (slate, the
        // mark), so just remove it.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { view -> view.remove() }
        }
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
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        screen?.setMethodCallHandler(null)
        screen = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        super.onDestroy()
        EngineKeeper.release(this)
    }
}
