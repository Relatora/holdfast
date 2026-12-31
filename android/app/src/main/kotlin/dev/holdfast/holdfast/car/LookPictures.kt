package dev.holdfast.holdfast.car

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import androidx.car.app.model.CarIcon
import androidx.core.graphics.drawable.IconCompat

/**
 * What a theme looks like: a corner of the map in its colours, with streets,
 * a main road, a motorway and your own road over them. The phone draws the
 * same corner (lib/car/car_theme.dart).
 */
class LookPictures {
    /** Kept while the page is open: a car asks for a page again and again. */
    private val made = HashMap<Pair<CarColors, Boolean>, CarIcon>()

    /** [picked]: with a tick on it, in the colour of its buttons. */
    fun of(colors: CarColors, picked: Boolean): CarIcon = made.getOrPut(colors to picked) {
        CarIcon.Builder(IconCompat.createWithBitmap(draw(colors, picked))).build()
    }

    internal fun draw(colors: CarColors, picked: Boolean): Bitmap {
        val bitmap = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val all = RectF(0f, 0f, SIZE.toFloat(), SIZE.toFloat())
        val fill = Paint(Paint.ANTI_ALIAS_FLAG)
        val line = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        canvas.save()
        canvas.clipPath(Path().apply { addRoundRect(all, CORNER, CORNER, Path.Direction.CW) })
        canvas.drawColor(colors.land)
        canvas.drawRect(0f, 60f, 34f, 112f, fill.apply { color = colors.green })
        canvas.drawOval(92f, 72f, 170f, 150f, fill.apply { color = colors.water })
        fun road(path: Path, edge: Int, color: Int, width: Float) {
            canvas.drawPath(path, line.apply { this.color = edge; strokeWidth = width + 4 })
            canvas.drawPath(path, line.apply { this.color = color; strokeWidth = width })
        }
        fun straight(x: Float, y: Float, toX: Float, toY: Float) = Path().apply {
            moveTo(x, y)
            lineTo(toX, toY)
        }
        road(straight(0f, 44f, 128f, 24f), colors.streetEdge, colors.street, 7f)
        road(straight(0f, 104f, 128f, 82f), colors.streetEdge, colors.road, 12f)
        road(straight(26f, -4f, 46f, 132f), colors.highwayEdge, colors.highway, 16f)
        val yours = Path().apply {
            moveTo(84f, 136f)
            lineTo(76f, 80f)
            quadTo(72f, 58f, 94f, 53f)
            lineTo(136f, 44f)
        }
        canvas.drawPath(yours, line.apply { color = colors.routeCasing; strokeWidth = 21f })
        line.shader = LinearGradient(0f, 128f, 0f, 44f, colors.route, colors.routeFar, Shader.TileMode.CLAMP)
        canvas.drawPath(yours, line.apply { strokeWidth = 14f })
        line.shader = null
        canvas.restore()

        // The list under it is the car's, light or dark: an edge that shows on both.
        val edge = if (picked) 9f else 3f
        val inside = RectF(all).apply { inset(edge / 2, edge / 2) }
        canvas.drawRoundRect(inside, CORNER, CORNER, line.apply { color = if (picked) colors.button else EDGE; strokeWidth = edge })
        if (picked) {
            canvas.drawCircle(98f, 98f, 27f, fill.apply { color = colors.onButton })
            canvas.drawCircle(98f, 98f, 23f, fill.apply { color = colors.button })
            val tick = Path().apply {
                moveTo(87f, 99f)
                lineTo(95f, 107f)
                lineTo(109f, 90f)
            }
            canvas.drawPath(tick, line.apply { color = colors.onButton; strokeWidth = 6f })
        }
        return bitmap
    }

    private companion object {
        const val SIZE = 128
        const val CORNER = 22f
        const val EDGE = 0xFF7A858C.toInt()
    }
}
