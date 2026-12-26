package dev.holdfast.holdfast.world

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import dev.holdfast.holdfast.harmless
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** `holdfast/world`: what lib/links/world_widget.dart tells the widget, and asks of it. */
internal object WorldChannel {
    /** One after the other: a new picture and new settings may come together. */
    private val work = Executors.newSingleThreadExecutor()

    /** [take] gives the event that was tapped, once. */
    fun open(context: Context, messenger: BinaryMessenger, take: () -> Map<String, String>?): MethodChannel {
        val app = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        return MethodChannel(messenger, "holdfast/world").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "settings" -> {
                        val settings = call.arguments as Map<*, *>
                        work.execute {
                            harmless("keeping the settings") {
                                if (WorldStore(app).keep(settings) && WorldWatch.isThere(app)) {
                                    // Out of offline mode there may be news.
                                    if (WorldStore(app).online) WorldRefresh.start(app)
                                    WorldWatch.draw(app)
                                }
                            }
                        }
                        result.success(null)
                    }
                    "picture" -> {
                        val text = call.arguments as String
                        work.execute {
                            harmless("keeping the picture") {
                                if (WorldWatch.isThere(app) && WorldStore(app).keep(text)) WorldWatch.draw(app)
                            }
                        }
                        result.success(null)
                    }
                    "take" -> {
                        val event = take()
                        if (event == null) {
                            result.success(null)
                        } else {
                            work.execute {
                                val answer = event + ("picture" to WorldStore(app).text())
                                main.post { result.success(answer) }
                            }
                        }
                    }
                    "canAdd" -> result.success(
                        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && manager(app).isRequestPinAppWidgetSupported,
                    )
                    "add" -> result.success(
                        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            manager(app).requestPinAppWidget(ComponentName(app, WorldWatch::class.java), null, null),
                    )
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun manager(context: Context) = AppWidgetManager.getInstance(context)
}
