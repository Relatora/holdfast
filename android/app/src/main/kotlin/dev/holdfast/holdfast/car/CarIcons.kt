package dev.holdfast.holdfast.car

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import androidx.car.app.model.CarColor
import androidx.car.app.model.CarIcon
import androidx.car.app.navigation.model.Lane
import androidx.car.app.navigation.model.LaneDirection
import androidx.car.app.navigation.model.Maneuver
import androidx.core.graphics.PathParser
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

    /** An arrow as it is painted on a lane: its bit in lib/routing/lanes.dart, how it is drawn, and the car's name for it. */
    private class LaneArrow(val bit: Int, val turn: String, val shape: Int)

    private val laneArrows = listOf(
        LaneArrow(1, "sharpLeft", LaneDirection.SHAPE_SHARP_LEFT),
        LaneArrow(2, "left", LaneDirection.SHAPE_NORMAL_LEFT),
        LaneArrow(4, "slightLeft", LaneDirection.SHAPE_SLIGHT_LEFT),
        LaneArrow(8, "straight", LaneDirection.SHAPE_STRAIGHT),
        LaneArrow(16, "slightRight", LaneDirection.SHAPE_SLIGHT_RIGHT),
        LaneArrow(32, "right", LaneDirection.SHAPE_NORMAL_RIGHT),
        LaneArrow(64, "sharpRight", LaneDirection.SHAPE_SHARP_RIGHT),
        LaneArrow(128, "uTurn", LaneDirection.SHAPE_U_TURN_LEFT),
    )

    fun lane(hint: CarNow.LaneHint): Lane = Lane.Builder().apply {
        for (arrow in laneArrows) {
            if (hint.arrows and arrow.bit != 0) addDirection(LaneDirection.create(arrow.shape, hint.take == arrow.bit))
        }
    }.build()

    /** The lanes side by side, for the space the car has for them: 294 by 44. */
    fun lanes(hints: List<CarNow.LaneHint>): CarIcon {
        val bitmap = Bitmap.createBitmap(882, 132, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val wide = minOf(120f, 882f / hints.size)
        val dashes = Paint(stroke).apply {
            strokeWidth = 5f
            alpha = 115
            strokeCap = Paint.Cap.BUTT
        }
        canvas.translate((882 - wide * hints.size) / 2, 0f)
        for ((i, hint) in hints.withIndex()) {
            if (i > 0) for (y in listOf(6f, 50f, 94f)) canvas.drawLine(i * wide, y, i * wide, y + 30, dashes)
            // The one to follow last, over the others.
            for (arrow in laneArrows.filter { hint.arrows and it.bit != 0 }.sortedBy { it.bit == hint.take }) {
                val faint = arrow.bit != hint.take
                // As one picture: where a faint line crosses its head it would show.
                val layer = canvas.saveLayerAlpha(null, if (faint) 97 else 255)
                canvas.translate(i * wide + wide / 2, 66f)
                val scale = minOf(0.92f, wide / 120f)
                canvas.scale(scale, scale)
                canvas.translate(-64f, -64f)
                // Several on one lane branch off from one line.
                if (laneArrows.count { hint.arrows and it.bit != 0 } > 1) canvas.translate(64f - stem(arrow.turn), 0f)
                turn(canvas, arrow.turn)
                canvas.restoreToCount(layer)
            }
        }
        return CarIcon.Builder(IconCompat.createWithBitmap(bitmap)).setTint(CarColor.DEFAULT).build()
    }

    /** The same arrow in [color], on a square of [ARROW] across. */
    internal fun arrow(canvas: Canvas, turn: String, color: Int) {
        stroke.color = color
        fill.color = color
        turn(canvas, turn)
        stroke.color = Color.WHITE
        fill.color = Color.WHITE
    }

    internal const val ARROW = SIZE

    /** What [name] looks like in [color], on a square of 24 across. */
    internal fun drawGlyph(canvas: Canvas, name: String, color: Int) {
        canvas.drawPath(glyph(if (name in glyphs) name else "hazard"), Paint(stroke).apply {
            this.color = color
            strokeWidth = 2.2f
        })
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

    /**
     * Pictures for the lists: a glyph on a diamond, the shape of a road
     * sign, in the theme's colour. Unlike the arrows the car does not tint them.
     */
    class Signs(private val colors: CarColors) {
        fun sign(name: String, orElse: String = "address"): CarIcon =
            sign(glyph(if (name in glyphs) name else orElse), colors.button, colors.onButton)

        /** For what isn't set yet, or takes something away. */
        fun quiet(name: String): CarIcon =
            if (colors === CarTheme.nightVision) sign(name) else sign(glyph(name), 0xFF59636B.toInt(), Color.WHITE)

        /** The place in the order of a trip. */
        fun number(n: Int): CarIcon = picture(colors.button, colors.onButton) {
            val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = colors.onButton
                textSize = 76f
                textAlign = Paint.Align.CENTER
                typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            }
            it.drawText("$n", 64f, 91f, text)
        }

        private fun sign(glyph: Path, ground: Int, ink: Int) = picture(ground, ink) {
            val pen = Paint(stroke).apply {
                color = ink
                strokeWidth = 2.4f
            }
            // The glyphs are drawn on a square of 24.
            it.translate(37f, 37f)
            it.scale(54 / 24f, 54 / 24f)
            it.drawPath(glyph, pen)
        }

        /** The edge is for lists of the same colour as [ground]: the car picks theirs. */
        private fun picture(ground: Int, edge: Int, draw: (Canvas) -> Unit): CarIcon {
            val bitmap = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val diamond = Path().apply {
                moveTo(64f, 5f)
                lineTo(123f, 64f)
                lineTo(64f, 123f)
                lineTo(5f, 64f)
                close()
            }
            canvas.drawPath(diamond, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ground })
            canvas.save()
            canvas.scale(0.9f, 0.9f, 64f, 64f)
            canvas.drawPath(diamond, Paint(stroke).apply {
                color = edge
                strokeWidth = 5f
            })
            canvas.restore()
            draw(canvas)
            return CarIcon.Builder(IconCompat.createWithBitmap(bitmap)).build()
        }
    }

    private fun glyph(name: String): Path = PathParser.createPathFromPathData(glyphs[name] ?: glyphs.getValue("address"))

    /** Named as lib/car/car_places.dart names them: kinds of places, by their category. */
    private val glyphs = mapOf(
        "home" to "M3 11 12 3.5 21 11M5.5 9.5V20h13V9.5M10 20v-6h4v6",
        "palette" to "M12 3A9 9 0 1 0 12 21C13.7 21 14 19.8 13.6 18.7C13.1 17.2 14 16 15.6 16H18A3 3 0 0 0 21 13C21 7.5 17 3 12 3ZM7 12.5h.1M9.5 7.8h.1M15 7.8h.1",
        "sun" to "M12 8A4 4 0 1 0 12 16A4 4 0 1 0 12 8M12 2.5v2M12 19.5v2M2.5 12h2M19.5 12h2M5.3 5.3l1.4 1.4M17.3 17.3l1.4 1.4M5.3 18.7l1.4 -1.4M17.3 6.7l1.4 -1.4",
        "moon" to "M20 14.5A8.5 8.5 0 0 1 9.5 4A8.5 8.5 0 1 0 20 14.5Z",
        "car" to "M4 17v-5l2 -6h12l2 6v5ZM4 12h16M7 14.7h.1M17 14.7h.1M6 17v2.5M18 17v2.5",
        "work" to "M3 8h18v11H3ZM9 8V5h6v3M3 13h18",
        "other" to "M12 11.5a4 4 0 1 0 0-8 4 4 0 0 0 0 8ZM4.5 20.5c.6-4 3.7-6 7.5-6s6.9 2 7.5 6",
        "address" to "M12 21.5c-4.5-5-7-8.3-7-11.8a7 7 0 0 1 14 0c0 3.5-2.5 6.8-7 11.8ZM12 7.2a2.4 2.4 0 1 0 0 4.8 2.4 2.4 0 0 0 0-4.8Z",
        "street" to "M5 21 9 3M19 21 15 3M12 4.5v2.5M12 11v2.5M12 17.5v2.5",
        "medical" to "M9 3.5h6V9h5.5v6H15v5.5H9V15H3.5V9H9Z",
        "grocery" to "M3 4h2.5l2.2 11h10.3l2-8H6.5M9 19.5v.1M17 19.5v.1",
        "bigbox" to "M4 9.5V20h16V9.5M3 9.5 5 4h14l2 5.5ZM9.5 20v-5.5h5V20",
        "hardware" to "M14.5 6.5a4.5 4.5 0 0 1 5.8-3.2l-2.8 2.8.4 2.4 2.4.4 2.7-2.7a4.5 4.5 0 0 1-6.2 5L8 20a2.3 2.3 0 0 1-3.5-3.5L13.5 8Z",
        "outdoor" to "M12 21v-7M12 14 6 14 10 8.5H8L12 3l4 5.5h-2L18 14Z",
        "water" to "M12 3c3.5 4.5 6 7.5 6 11a6 6 0 0 1-12 0c0-3.5 2.5-6.5 6-11Z",
        "fuel" to "M4 20.5V4h9v16.5M3 20.5h11M4 10h9M13 8h2.5v8.5a1.8 1.8 0 0 0 3.6 0V9L16.5 6",
        "shelter" to "M12 3.5 2.5 20h19ZM12 11 8 20M12 11l4 9",
        "airport" to "M12 2.5c1 0 1.5 1.2 1.5 2.5v4.5l7.5 5v2l-7.5-2.5v4l2.5 2v1.5l-4-1-4 1V20l2.5-2v-4L3 16.5v-2l7.5-5V5c0-1.3.5-2.5 1.5-2.5Z",
        "lodging" to "M3 18.5V6M3 15.500h18v3M21 15.500V13a3 3 0 0 0-3-3h-7v5.500M7 9.500a1.700 1.700 0 1 0 0 3.400 1.700 1.700 0 0 0 0-3.400Z",
        "parking" to "M7.5 20.5V4H13a4.8 4.8 0 0 1 0 9.6H7.5",
        "business" to "M4.5 11.5V20h15v-8.5M3 8.5 5 4h14l2 4.5a3 3 0 0 1-6 0 3 3 0 0 1-6 0 3 3 0 0 1-6 0ZM10 20v-5h4v5",
        // Road signs that the map lacks, as RoadSign in lib/routing/road_signs.dart names them.
        "light" to "M8 2.5h8v19H8ZM12 5a1.3 1.3 0 1 0 0 2.6A1.3 1.3 0 0 0 12 5ZM12 10.700a1.3 1.3 0 1 0 0 2.6 1.3 1.3 0 0 0 0-2.6ZM12 16.400a1.3 1.3 0 1 0 0 2.6 1.3 1.3 0 0 0 0-2.6Z",
        "stop" to "M8.300 3h7.400L21 8.300v7.400L15.700 21H8.300L3 15.700V8.300ZM7.500 12h9",
        // What can be reported, as HazardType in lib/hazards/hazard.dart names it.
        "hazard" to "M12 3.5 2.5 20h19ZM12 10v4.5M12 17.2v.1",
        "trafficJam" to "M8.5 2.5h7v19h-7ZM12 5a1.2 1.2 0 1 0 0 2.4A1.2 1.2 0 0 0 12 5ZM12 10.8a1.2 1.2 0 1 0 0 2.4 1.2 1.2 0 0 0 0-2.4ZM12 16.6a1.2 1.2 0 1 0 0 2.4 1.2 1.2 0 0 0 0-2.4Z",
        "police" to "M4.5 20.5h15M7 20.5v-6a5 5 0 0 1 10 0v6M12 3v2.5M4.5 6.5l2 2M19.5 6.5l-2 2",
        "crash" to "M12 2.5l2.2 5.3 5.3-2.3-2.3 5.3 5.3 2.2-5.3 2.2 2.3 5.3-5.3-2.3L12 23l-2.2-4.800-5.3 2.3 2.3-5.3L1.5 13l5.3-2.2-2.3-5.3 5.3 2.3Z",
        "roadObject" to "M4 8l8-4 8 4v8l-8 4-8-4ZM4 8l8 4 8-4M12 12v8",
        "stoppedVehicle" to "M4 16v-4l2.5-5.5h11L20 12v4ZM4 12h16M7 16v2.5M17 16v2.5",
        "roadBlocked" to "M3 8h18v7H3ZM7 15l4-7M13 15l4-7M6 15v5M18 15v5",
        "roadworks" to "M4 20.5h16M6.5 20.5 11 4h2l4.5 16.5M9.3 10.5h5.400M8 15.5h8",
        "roadWeather" to "M12 2.5v19M3.800 7.2l16.400 9.600M20.2 7.2 3.800 16.800",
        "fire" to "M12 21.5c-4 0-6.5-2.700-6.5-6.3 0-4.2 4-5.700 3.700-11.700 4 1.700 5.3 5 5 7.700 1-.5 1.600-1.5 1.800-2.700 1.700 1.900 2.5 4.2 2.5 6.5 0 3.800-2.5 6.5-6.5 6.5Z",
        "flood" to "M3 9c2-2 4-2 6 0s4 2 6 0 4-2 6 0M3 15c2-2 4-2 6 0s4 2 6 0 4-2 6 0",
        "powerLines" to "M13 2.5 5 13.5h6l-1 8 8-11h-6Z",
        "gasLeak" to "M7 18.5a4.5 4.5 0 0 1 0-9 5.5 5.5 0 0 1 10.5 1.2 4 4 0 0 1-.5 7.800Z",
        "peopleHurt" to "M9 11a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7ZM3 20c.4-3.600 2.600-5.5 6-5.5 1.2 0 2.2.2 3.100.7M18 13v7M14.5 16.5h7",
        "chemicalSpill" to "M9 3h6M10 3v6L4.800 18.5a1.400 1.400 0 0 0 1.2 2h12a1.400 1.400 0 0 0 1.2-2L14 9V3M7.5 15h9",
        "structuralCollapse" to "M3 20.5h18M5 20.5V7l7-3.5L19 7v13.5M12.5 7.5l-3 4.5 4.5 2-2.5 6.5",
        "unrest" to "M12 10.5a3 3 0 1 0 0-6 3 3 0 0 0 0 6ZM6.5 20c.2-4 2.5-6 5.5-6s5.3 2 5.5 6M5 11.5a2.2 2.2 0 1 1 .8-4.2M19 11.5a2.2 2.2 0 1 0-.8-4.2M2 17.5c.1-1.6.9-2.7 2.2-3.2M22 17.5c-.1-1.6-.9-2.7-2.2-3.2",
        "contaminatedWater" to "M12 3c3.5 4.5 6 7.5 6 11a6 6 0 0 1-12 0c0-3.5 2.5-6.5 6-11ZM10 12l4 4M14 12l-4 4",
        "volcanicAsh" to "M7 13.5a4 4 0 0 1 0-8 5 5 0 0 1 9.5 1 3.5 3.5 0 0 1 .5 7ZM7.5 17.5v.1M12 17.5v.1M16.5 17.5v.1M9.7 21.5v.1M14.2 21.5v.1",
        "volcanicEruption" to "M2.5 20.5 9 11h6l6.5 9.5ZM12 7.5V2.5M8 7.5 6 4M16 7.5 18 4",
        "earthquake" to "M2 12.5h3.5L8 6l3.5 13.5 3-15.5 2.5 11 1.5-2.5H22",
        "lava" to "M2.5 20.5 8.5 6h7l6 14.5ZM8.5 6c0 3 2 3 2 5.5S9 14.5 9 16.5M15.5 6c0 2.5-1.5 3-1.5 5.5",
        "tsunami" to "M2.5 20c4.5-.5 4-14 12-15 3.5-.3 6 2 6 4.5-2.5-1.8-5.5-.7-5.5 2.5 0 4 3 7.5 6.5 8Z",
        "nuclearDetonation" to "M8 12.5a4 4 0 0 1-1-7.8 5.5 5.5 0 0 1 10 0 4 4 0 0 1-1 7.8ZM10 12.5c0 4-1 6-3.5 8.5h11C15 18.5 14 16.5 14 12.5",
        "radiation" to "M12 12.5v.1M10 9 7.3 4.3A9.5 9.5 0 0 1 16.8 4.3L14 9A4 4 0 0 0 10 9ZM16 12.5 21.5 12.5A9.5 9.5 0 0 1 16.8 20.7L14 16A4 4 0 0 0 16 12.5ZM10 16 7.3 20.7A9.5 9.5 0 0 1 2.5 12.5L8 12.5A4 4 0 0 0 10 16Z",
        "leadDust" to "M6 7v.1M12 4.5v.1M18 7.5v.1M8.5 12v.1M14.5 11.5v.1M20 14v.1M4 15.5v.1M11 17v.1M16.5 18.5v.1M7 20.5v.1",
        "emp" to "M10.5 6.5 13.5 2.5l-.8 6.5H18l-2.5 3.5M13 16l-3.5 5.5 1-7.5H6l2-3M3.5 3.5l17 17",
        "noInternet" to "M2.5 9.5a14 14 0 0 1 4.5-3M21.5 9.5a14 14 0 0 0-10.5-4M6 13.5a8.5 8.5 0 0 1 4-2.2M18 13.5a8.5 8.5 0 0 0-2.5-1.7M12 18.5v.1M4 3.5l16.5 16.5",
        "nearest" to "M12 4a8 8 0 1 0 0 16 8 8 0 0 0 0-16ZM12 1.5V7M12 17v5.5M1.5 12H7M17 12h5.5",
        "recent" to "M4 12a8 8 0 1 0 2.6-5.9M6.9 2.500v3.900h-3.900M12 7.500V12l3 2",
        "search" to "M10.5 4a6.5 6.5 0 1 0 0 13 6.5 6.5 0 0 0 0-13ZM15.5 15.5 21 21",
        "go" to "M12 3 19.5 20.5 12 16.5 4.5 20.5Z",
        "add" to "M12 4.5v15M4.5 12h15",
        "order" to "M7 4v16M7 20l-3.5-3.5M7 20l3.5-3.5M17 20V4M17 4l-3.5 3.5M17 4l3.5 3.5",
        "voice" to "M4 9.5v5h3.5L13 19V5L7.5 9.5ZM16.5 9a4.5 4.5 0 0 1 0 6",
        "tones" to "M9 18V5.5L19.5 3.5V16M9 18a2.7 2.7 0 1 1-5.4 0 2.7 2.7 0 0 1 5.4 0ZM19.5 16a2.7 2.7 0 1 1-5.4 0 2.7 2.7 0 0 1 5.4 0Z",
        "off" to "M4 9.5v5h3.5L13 19V5L7.5 9.5ZM16.5 9.5l5 5M21.5 9.5l-5 5",
        "end" to "M7 21V4M7 4.5h11l-2.8 3.8L18 12H7",
        "up" to "M12 20V5M6 11l6-6 6 6",
        "bin" to "M5 7h14M9 7V4h6v3M7 7l1 13h8l1-13",
    )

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
                val bendX = stem(turn)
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

    /** How far across an arrow starts: a turn to the right from the left, to be in the middle as a whole. */
    private fun stem(turn: String) = if (turn == "uTurn") 92f else 64f - (angles[turn] ?: 0) / 90f * 16f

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
