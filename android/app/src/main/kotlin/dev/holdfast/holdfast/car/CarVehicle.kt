package dev.holdfast.holdfast.car

import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import kotlin.math.ceil
import kotlin.math.hypot
import kotlin.math.max

/**
 * The vehicle picked on the phone, as the phone draws it: flat slices, each a
 * little higher than the one before (lib/vehicle/vehicle_model.dart).
 */
class CarVehicle(private val length: Float, private val width: Float, private val size: Float, private val slices: List<Slice>) {
    class Slice(val z: Float, val shapes: List<Pair<Path, Int>>)

    private var picture: Bitmap? = null
    private var pictureOf: Any? = null

    /**
     * Seen from behind, [scale] pixels to one of its own, leaning as the ground
     * does. It always points up the road, so one picture serves every frame.
     */
    fun picture(scale: Float, squash: Float, rise: Float, red: Boolean): Bitmap {
        val of = listOf(scale, squash, rise, red)
        picture?.takeIf { pictureOf == of }?.let { return it }
        return draw(scale * size, squash, rise, red).also {
            picture = it
            pictureOf = of
        }
    }

    private fun draw(scale: Float, squash: Float, rise: Float, red: Boolean): Bitmap {
        val top = slices.last().z
        val half = ceil((hypot(length, width) / 2 + 8 + top * rise) * scale).toInt()
        val bitmap = Bitmap.createBitmap(half * 2, half * 2, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.translate(half.toFloat(), half.toFloat())
        canvas.scale(scale, scale)
        val brush = Paint(Paint.ANTI_ALIAS_FLAG)
        if (!red) {
            brush.color = 0x73000000
            brush.maskFilter = BlurMaskFilter(3f, BlurMaskFilter.Blur.NORMAL)
            canvas.save()
            canvas.scale(1f, squash)
            val shadow = RectF(-width / 2 - 3, -length / 2 - 3, width / 2 + 3, length / 2 + 3)
            canvas.drawRoundRect(shadow, width / 2.4f, width / 2.4f, brush)
            canvas.restore()
            brush.maskFilter = null
        }
        slices.forEachIndexed { i, slice ->
            // Seen this close the gaps would show, so each slice is drawn up to the next.
            val next = slices.getOrNull(i + 1)?.z ?: slice.z
            val times = max(1, ceil((next - slice.z) * rise * scale).toInt())
            for (n in 0 until times) {
                canvas.save()
                canvas.translate(0f, -(slice.z + (next - slice.z) * n / times) * rise)
                canvas.scale(1f, squash)
                for ((path, color) in slice.shapes) {
                    brush.color = if (red) reds(color) else color
                    canvas.drawPath(path, brush)
                }
                canvas.restore()
            }
        }
        return bitmap
    }

    companion object {
        /** For night vision: as bright as [color] is, in red alone. */
        internal fun reds(color: Int): Int {
            val light = (Color.red(color) * 0.4f + Color.green(color) * 0.45f + Color.blue(color) * 0.15f) / 255
            return Color.argb(Color.alpha(color), (30 + 210 * light).toInt(), (24 * light).toInt(), 0)
        }

        fun of(m: Map<*, *>): CarVehicle {
            fun float(name: String) = (m[name] as Number).toFloat()
            return CarVehicle(
                float("length"),
                float("width"),
                float("size"),
                (m["slices"] as List<*>).map { slice ->
                    slice as Map<*, *>
                    Slice(
                        (slice["z"] as Number).toFloat(),
                        (slice["shapes"] as List<*>).map { shape ->
                            shape as Map<*, *>
                            outline(shape["points"] as DoubleArray, shape["ends"] as IntArray) to (shape["color"] as Number).toInt()
                        },
                    )
                },
            )
        }

        private fun outline(points: DoubleArray, ends: IntArray) = Path().apply {
            var start = 0
            for (end in ends) {
                for (i in start until end) {
                    val x = points[i * 2].toFloat()
                    val y = points[i * 2 + 1].toFloat()
                    if (i == start) moveTo(x, y) else lineTo(x, y)
                }
                close()
                start = end
            }
        }
    }
}
