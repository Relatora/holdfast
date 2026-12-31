package dev.holdfast.holdfast.car

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import kotlin.math.cos
import kotlin.math.sin

/** The app's own face, out of the phone app's files. */
internal fun appFont(context: Context, name: String): Typeface = try {
    Typeface.createFromAsset(context.assets, "flutter_assets/assets/fonts/$name.ttf")
} catch (_: RuntimeException) {
    Typeface.DEFAULT_BOLD
}

/**
 * The road signs themselves, without a post: for the map ([CarMap]) and for
 * the lists ([ReportPictures]). They differ in shape, not only in colour.
 */
class RoadSignFaces(words: Typeface) {
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val line = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
    }
    private val label = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = words
        textAlign = Paint.Align.CENTER
    }
    private val shape = Path()

    /** [sign] around [x], [middle]: some 40 [dp] high. */
    fun draw(canvas: Canvas, sign: RoadSign, x: Float, middle: Float, dp: Float, colors: CarColors) {
        val white = white(colors)
        val black = black(colors)
        val red = red(colors)
        when (sign) {
            RoadSign.LIGHT -> {
                for ((color, more) in listOf(white to 1.8f * dp, black to 0f)) {
                    fill.color = color
                    val case = RectF(x - 10 * dp - more, middle - 20 * dp - more, x + 10 * dp + more, middle + 20 * dp + more)
                    canvas.drawRoundRect(case, 6 * dp + more, 6 * dp + more, fill)
                }
                // All three lit: which one is, nobody has told us.
                LAMPS.forEachIndexed { i, lamp ->
                    fill.color = if (isRed(colors)) colors.halo else lamp
                    canvas.drawCircle(x, middle + (i - 1) * 12.5f * dp, 4.8f * dp, fill)
                }
            }
            RoadSign.STOP -> {
                for ((color, radius) in listOf(black to 19f, white to 17.4f, red to 15.2f)) {
                    shape.rewind()
                    for (i in 0 until 8) {
                        val turn = (Math.PI / 8 + i * Math.PI / 4).toFloat()
                        val out = radius * dp / cos(Math.PI / 8).toFloat()
                        if (i == 0) shape.moveTo(x + out * cos(turn), middle + out * sin(turn))
                        else shape.lineTo(x + out * cos(turn), middle + out * sin(turn))
                    }
                    shape.close()
                    fill.color = color
                    canvas.drawPath(shape, fill)
                }
                label.textSize = 14.5f * dp
                label.color = white
                canvas.drawText("STOP", x, middle + 5 * dp, label)
            }
            // The crossed boards that stand at a railway nearly everywhere.
            RoadSign.RAIL -> {
                val boards = listOf(Triple(black, 13f, 18.2f), Triple(white, 10.6f, 17f), Triple(red, 8.4f, 15.8f), Triple(white, 4.6f, 13.6f))
                for ((color, width, length) in boards) {
                    line.color = color
                    line.strokeWidth = width * dp
                    for (slope in listOf(0.62f, -0.62f)) {
                        val dx = cos(slope) * length * dp
                        val dy = sin(slope) * length * dp
                        canvas.drawLine(x - dx, middle - dy, x + dx, middle + dy, line)
                    }
                }
            }
        }
    }

    companion object {
        /** A traffic light's own three. */
        val LAMPS = intArrayOf(0xFFFF4B3E.toInt(), 0xFFFFC02E.toInt(), 0xFF3DDC74.toInt())

        private fun isRed(colors: CarColors) = colors.sky == Sky.RED

        /** A sign's own colours; at night only the red that is safe for the eyes. */
        fun white(colors: CarColors) = if (isRed(colors)) colors.halo else 0xFFFFFFFF.toInt()
        fun black(colors: CarColors) = if (isRed(colors)) colors.text else 0xFF14171A.toInt()
        fun red(colors: CarColors) = if (isRed(colors)) colors.danger else 0xFFC4122F.toInt()
    }
}
