package dev.holdfast.holdfast.home

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.graphics.Rect
import android.net.Uri
import android.os.Bundle
import android.util.TypedValue
import android.widget.RemoteViews
import dev.holdfast.holdfast.MainActivity
import dev.holdfast.holdfast.R
import dev.holdfast.holdfast.harmless
import dev.holdfast.holdfast.world.Tint
import dev.holdfast.holdfast.world.WorldLook
import dev.holdfast.holdfast.world.WorldStore
import dev.holdfast.holdfast.world.forSizes
import java.io.IOException
import kotlin.concurrent.thread
import kotlin.math.min

/**
 * Two widgets of buttons that open the app right where they say: a report of
 * that kind, or the nearest places of that sort. They know nothing about where
 * the person is, and send nothing: others see a home screen too, and a finger
 * slips on it.
 */
internal enum class Shortcuts(val key: String, val title: Int, val provider: Class<out ShortcutWidget>) {
    REPORT("report", R.string.quick_report_title, QuickReport::class.java),
    NEAREST("nearest", R.string.nearest_help, NearestHelp::class.java);

    fun component(context: Context) = ComponentName(context, provider)

    /** The picture of one button. Null when there is none of that name. */
    fun picture(context: Context, kind: String): Bitmap? = when (this) {
        REPORT -> try {
            // The car's film of that hazard, six pictures across: the one that shows best standing still.
            context.assets.open("car/signs/$kind.webp").use(BitmapFactory::decodeStream)?.let { film ->
                val side = film.width / 6
                Bitmap.createBitmap(film, STILL % 6 * side, STILL / 6 * side, side, side).also { if (it !== film) film.recycle() }
            }
        } catch (_: IOException) {
            null
        }
        NEAREST -> near[kind]?.let { BitmapFactory.decodeResource(context.resources, it) }
    }

    companion object {
        /** lib/map/scenes/hazard_scene.dart, stillScene, of 24 pictures. */
        private const val STILL = 7

        private val near = mapOf(
            "medical" to R.drawable.near_medical, "water" to R.drawable.near_water,
            "shelter" to R.drawable.near_shelter, "grocery" to R.drawable.near_grocery,
            "fuel" to R.drawable.near_fuel, "hardware" to R.drawable.near_hardware,
            "bigbox" to R.drawable.near_bigbox, "airport" to R.drawable.near_airport,
            "lodging" to R.drawable.near_lodging,
        )

        /** Draws every one there is. Not on the main thread. */
        fun draw(context: Context) = entries.forEach { which ->
            harmless("drawing the buttons") {
                val manager = AppWidgetManager.getInstance(context)
                val ids = manager.getAppWidgetIds(which.component(context))
                if (ids.isEmpty()) return@harmless
                val face = ShortcutFace(context, which)
                for (id in ids) manager.updateAppWidget(id, forSizes(manager.getAppWidgetOptions(id), face::forSize))
            }
        }
    }
}

abstract class ShortcutWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = drawLater(context)

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) =
        drawLater(context)

    private fun drawLater(context: Context) {
        val pending = goAsync()
        thread(name = "shortcuts") {
            try {
                Shortcuts.draw(context)
            } finally {
                pending?.finish()
            }
        }
    }

    companion object {
        /** What a button opens the app with, for MainActivity. */
        const val OPEN = "dev.holdfast.holdfast.SHORTCUT"
        private const val SCHEME = "holdfast-shortcut"

        internal fun intent(context: Context, which: Shortcuts, kind: String): Intent =
            // Android tells intents apart by their address, not by the extras.
            Intent(context, MainActivity::class.java).setAction(OPEN).setData(Uri.fromParts(SCHEME, "${which.key}/$kind", null))

        /** The button that [intent] is from, if it is from one: "report" and "fire". */
        fun pressed(intent: Intent): Map<String, String>? {
            if (intent.action != OPEN || intent.data?.scheme != SCHEME) return null
            val (what, kind) = intent.data?.schemeSpecificPart?.split('/')?.takeIf { it.size == 2 } ?: return null
            return mapOf("what" to what, "kind" to kind)
        }
    }
}

/** What people report most, in their own order. */
class QuickReport : ShortcutWidget()

/** A hospital, water, shelter and so on. */
class NearestHelp : ShortcutWidget()

/** One of the two as it looks now, for any size. */
internal class ShortcutFace(private val context: Context, private val which: Shortcuts) {
    private val store = WorldStore(context)
    private val tint = Tint(context, store.looks)

    /** The app hands these over: their names, and the words on them. */
    private val buttons = store.buttons(which.key)
    private val pictures = mutableMapOf<String, Bitmap?>()

    /** For a widget of [width] by [height], in dp. */
    fun forSize(width: Float, height: Float): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.shortcut_card)
        tint.color(views, R.id.shortcut_card, "setColorFilter") { it.card }
        tint.color(views, R.id.shortcut_title, "setTextColor") { it.ink }
        views.removeAllViews(R.id.shortcut_rows)
        if (buttons.isEmpty()) {
            // Put here before the app was ever opened.
            views.setTextViewText(R.id.shortcut_title, context.getString(R.string.shortcut_first))
            views.setOnClickPendingIntent(R.id.shortcut_root, pending(Intent(context, MainActivity::class.java)))
            return views
        }
        views.setTextViewText(R.id.shortcut_title, context.getString(which.title))
        val (across, down) = grid(width, height, buttons.size)
        // A picture as large as the row would leave its word far below it.
        val spare = (((height - 38) / down - 92).coerceAtLeast(0f) / 2 * context.resources.displayMetrics.density).toInt()
        val shown = buttons.take(across * down)
        val letters = letters(shown.map { it.second }, (width - 8) / across - 3)
        for (line in shown.chunked(across)) {
            val row = RemoteViews(context.packageName, R.layout.shortcut_row)
            for ((kind, word) in line) row.addView(R.id.shortcut_row, button(kind, word, spare, letters))
            views.addView(R.id.shortcut_rows, row)
        }
        return views
    }

    private fun button(kind: String, word: String, spare: Int, letters: Float) = RemoteViews(
        context.packageName, R.layout.shortcut_button,
    ).apply {
        if (spare > 0) setViewPadding(R.id.shortcut_button, 0, spare, 0, spare)
        setImageViewBitmap(R.id.shortcut_picture, pictures.getOrPut(kind) { which.picture(context, kind)?.let(::forNight) })
        setTextViewText(R.id.shortcut_word, word)
        setTextViewTextSize(R.id.shortcut_word, TypedValue.COMPLEX_UNIT_PX, letters)
        tint.color(this, R.id.shortcut_word, "setTextColor") { it.ink }
        setContentDescription(R.id.shortcut_button, "${context.getString(which.title)}: $word")
        setOnClickPendingIntent(R.id.shortcut_button, pending(ShortcutWidget.intent(context, which, kind)))
    }

    /** The person's own letter size in pixels, or as much of it as the longest of [words] has [room] for, in dp. */
    private fun letters(words: List<String>, room: Float): Float {
        val screen = context.resources.displayMetrics
        val size = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, 12f, screen)
        val paint = Paint().apply { textSize = size }
        val widest = words.maxOf(paint::measureText)
        return size * min(1f, room * screen.density / widest).coerceAtLeast(0.6f)
    }

    /** In night vision only reds, as everywhere. */
    private fun forNight(picture: Bitmap): Bitmap {
        if (tint.look != WorldLook.NIGHT) return picture
        val red = Bitmap.createBitmap(picture.width, picture.height, Bitmap.Config.ARGB_8888)
        val paint = Paint(Paint.FILTER_BITMAP_FLAG).apply {
            colorFilter = ColorMatrixColorFilter(
                ColorMatrix(
                    floatArrayOf(
                        0.45f, 0.45f, 0.2f, 0f, 0f,
                        0.10f, 0.10f, 0.05f, 0f, 0f,
                        0.03f, 0.03f, 0.02f, 0f, 0f,
                        0f, 0f, 0f, 1f, 0f,
                    ),
                ),
            )
        }
        val all = Rect(0, 0, picture.width, picture.height)
        Canvas(red).drawBitmap(picture, all, all, paint)
        return red
    }

    private fun pending(intent: Intent) = PendingIntent.getActivity(
        context, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    companion object {
        /** How many buttons fit across and down, for a finger and for the words. No row is left half empty. */
        fun grid(width: Float, height: Float, buttons: Int): Pair<Int, Int> {
            val most = ((width - 12) / 64).toInt().coerceIn(2, 4).coerceAtMost(buttons)
            val rows = ((height - 38) / 58).toInt().coerceAtLeast(1)
            // Only full rows. Nine buttons are three rows of three, where two of four would hide one.
            return (minOf(2, most)..most)
                .map { it to rows.coerceAtMost((buttons / it).coerceAtLeast(1)) }
                .maxWith(compareBy({ it.first * it.second }, { it.first }))
        }
    }
}
