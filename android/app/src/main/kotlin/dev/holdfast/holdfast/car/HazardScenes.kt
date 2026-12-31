package dev.holdfast.holdfast.car

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import java.io.IOException

/**
 * The phone's moving pictures of the hazards: a siren that flashes, flames
 * that lick. tool/render_car_signs_test.dart films one loop of each, as a
 * sheet of [FRAMES] frames, so the car plays the very same scenes.
 */
class HazardScenes(private val context: Context) {
    /** Only those on the map now: a sheet takes 1.5 MB once it is unpacked. */
    private val sheets = HashMap<String, Bitmap?>()
    private val from = Rect()
    private val to = RectF()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)

    /**
     * Draws [kind] in a circle of [radius] around [x], [y]: as it is [millis]
     * into its loop, or its one still moment; [faint] while nobody has confirmed
     * it.
     */
    fun draw(canvas: Canvas, kind: String, x: Float, y: Float, radius: Float, millis: Long?, night: Boolean, faint: Boolean = false) {
        val sheet = sheets.getOrPut(kind) { load(kind) ?: load("other") } ?: return
        val size = sheet.width / ACROSS
        val frame = if (millis == null) STILL else (Math.floorMod(millis, LOOP_MILLIS) * FRAMES / LOOP_MILLIS).toInt()
        val left = frame % ACROSS * size
        val top = frame / ACROSS * size
        from.set(left, top, left + size, top + size)
        to.set(x - radius, y - radius, x + radius, y + radius)
        paint.colorFilter = if (night) RED else null
        paint.alpha = if (faint) 200 else 255
        canvas.drawBitmap(sheet, from, to, paint)
    }

    /** The one still moment of [kind], or null for a kind without a scene. */
    fun still(kind: String): Bitmap? = open("car/stills/$kind.webp")

    /** Draws [picture], from [still], as [draw] does. */
    fun draw(canvas: Canvas, picture: Bitmap, x: Float, y: Float, radius: Float, night: Boolean) {
        to.set(x - radius, y - radius, x + radius, y + radius)
        paint.colorFilter = if (night) RED else null
        paint.alpha = 255
        canvas.drawBitmap(picture, null, to, paint)
    }

    /** Lets go of the films of all but [kinds]. */
    fun keep(kinds: Set<String>) {
        sheets.keys.retainAll(kinds)
    }

    private fun load(kind: String): Bitmap? = open("car/signs/$kind.webp")

    private fun open(file: String): Bitmap? = try {
        context.assets.open(file).use(BitmapFactory::decodeStream)
    } catch (_: IOException) {
        null
    }

    companion object {
        const val FRAMES = 24
        private const val ACROSS = 6

        /** As sceneLoop and stillScene in lib/map/scenes/hazard_scene.dart. */
        const val LOOP_MILLIS = 2400L
        private const val STILL = 7

        /** How often a moving sign changes. */
        const val FRAME_MILLIS = LOOP_MILLIS / FRAMES

        /** Night vision has one colour: brightness alone tells things apart. */
        private val RED = ColorMatrixColorFilter(
            ColorMatrix(
                floatArrayOf(
                    0.45f, 0.42f, 0.25f, 0f, 0f,
                    0.03f, 0.03f, 0.02f, 0f, 0f,
                    0f, 0f, 0f, 0f, 0f,
                    0f, 0f, 0f, 1f, 0f,
                ),
            ),
        )
    }
}
