package dev.holdfast.holdfast.car

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import androidx.car.app.model.CarColor
import androidx.car.app.model.CarIcon
import androidx.car.app.navigation.model.Maneuver
import androidx.core.graphics.drawable.IconCompat
import kotlin.math.cos
import kotlin.math.sin

/**
 * The few pictures the car needs, drawn here: turn arrows differ only in
 * their angle, and the car tints them to suit its own colours.
 */
object CarIcons {
    private const val SIZE = 128

    /** How far each turn goes round, in degrees to the right. */
    private val angles = mapOf(
        "straight" to 0,
        "slightLeft" to -45,
        "left" to -90,
        "sharpLeft" to -135,
        "slightRight" to 45,
        "right" to 90,
        "sharpRight" to 135,
    )

    fun maneuver(turn: String): Maneuver {
        val type = when (turn) {
            "start" -> Maneuver.TYPE_DEPART
            "straight" -> Maneuver.TYPE_STRAIGHT
            "slightLeft" -> Maneuver.TYPE_TURN_SLIGHT_LEFT
            "left" -> Maneuver.TYPE_TURN_NORMAL_LEFT
            "sharpLeft" -> Maneuver.TYPE_TURN_SHARP_LEFT
            "slightRight" -> Maneuver.TYPE_TURN_SLIGHT_RIGHT
            "right" -> Maneuver.TYPE_TURN_NORMAL_RIGHT
            "sharpRight" -> Maneuver.TYPE_TURN_SHARP_RIGHT
            "uTurn" -> Maneuver.TYPE_U_TURN_LEFT
            "arrive" -> Maneuver.TYPE_DESTINATION
            else -> Maneuver.TYPE_UNKNOWN
        }
        return Maneuver.Builder(type).setIcon(icon { turn(it, turn) }).build()
    }

    val zoomIn by lazy { icon { plus(it, vertical = true) } }
    val zoomOut by lazy { icon { plus(it, vertical = false) } }

    /** A ring with a dot: back to where you are. */
    val recentre by lazy {
        icon {
            it.drawCircle(64f, 64f, 34f, stroke)
            it.drawCircle(64f, 64f, 13f, fill)
            for ((x, y) in listOf(0f to -1f, 1f to 0f, 0f to 1f, -1f to 0f)) {
                it.drawLine(64 + x * 38, 64 + y * 38, 64 + x * 52, 64 + y * 52, stroke)
            }
        }
    }

    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        style = Paint.Style.STROKE
        strokeWidth = 12f
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }

    private fun icon(draw: (Canvas) -> Unit): CarIcon {
        val bitmap = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
        draw(Canvas(bitmap))
        return CarIcon.Builder(IconCompat.createWithBitmap(bitmap)).setTint(CarColor.DEFAULT).build()
    }

    private fun plus(canvas: Canvas, vertical: Boolean) {
        canvas.drawLine(30f, 64f, 98f, 64f, stroke)
        if (vertical) canvas.drawLine(64f, 30f, 64f, 98f, stroke)
    }

    private fun turn(canvas: Canvas, turn: String) {
        when (turn) {
            "arrive" -> {
                val pin = Path().apply {
                    moveTo(64f, 116f)
                    cubicTo(20f, 70f, 24f, 14f, 64f, 14f)
                    cubicTo(104f, 14f, 108f, 70f, 64f, 116f)
                    close()
                }
                canvas.drawPath(pin, stroke)
                canvas.drawCircle(64f, 54f, 13f, fill)
            }
            "uTurn" -> {
                canvas.drawPath(
                    Path().apply {
                        moveTo(92f, 112f)
                        lineTo(92f, 52f)
                        cubicTo(92f, 10f, 38f, 10f, 38f, 52f)
                        lineTo(38f, 74f)
                    },
                    stroke,
                )
                head(canvas, 38f, 96f, 180)
            }
            else -> {
                val angle = angles[turn] ?: 0
                val radians = Math.toRadians(angle.toDouble())
                // Up the road, then off it: the bend sits lower the sharper it is.
                val bendX = 64f - angle / 90f * 16f
                val bendY = if (angle == 0) 64f else 58f
                val tipX = bendX + (sin(radians) * 46).toFloat()
                val tipY = bendY - (cos(radians) * 46).toFloat()
                canvas.drawPath(
                    Path().apply {
                        moveTo(bendX, 116f)
                        lineTo(bendX, bendY)
                        lineTo(bendX + (sin(radians) * 26).toFloat(), bendY - (cos(radians) * 26).toFloat())
                    },
                    stroke,
                )
                head(canvas, tipX, tipY, angle)
            }
        }
    }

    /** An arrowhead whose tip is at [x], [y], pointing [angle] from up. */
    private fun head(canvas: Canvas, x: Float, y: Float, angle: Int) {
        canvas.save()
        canvas.rotate(angle.toFloat(), x, y)
        canvas.drawPath(
            Path().apply {
                moveTo(x, y)
                lineTo(x + 22, y + 30)
                lineTo(x - 22, y + 30)
                close()
            },
            fill,
        )
        canvas.restore()
    }
}
