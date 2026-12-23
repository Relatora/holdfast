package dev.holdfast.holdfast.car

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PathMeasure
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Typeface
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Surface
import androidx.car.app.SurfaceCallback
import androidx.car.app.SurfaceContainer
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * The map behind the car's controls: the water and streets around you, the
 * clouds, your road and you, the way you are heading up.
 *
 * It is drawn from the maps already on the phone, so it needs no
 * signal, and it is simpler than the phone's map on purpose: a glance has
 * to be enough. Lines are kept in metres from a fixed point and scaled as
 * they are drawn, so moving costs no more than standing still.
 */
class CarMap(private val context: Context) : SurfaceCallback {
    var colors: CarColors = CarColors.dusk
        set(value) {
            field = value
            redraw()
        }

    private var surface: Surface? = null
    private var area = Rect()
    private var dp = 1f

    /** How much of the driver's own zoom is on top of the usual one. */
    private var zoom = 1f

    /** How far the map was dragged from you, in pixels of the screen. */
    private var dragX = 0f
    private var dragY = 0f

    // --- What is drawn, in metres east and south of [originLat], [originLon]

    private var originLat = Double.NaN
    private var originLon = 0.0
    private var perLon = 1.0

    private class HazardShape(
        val x: Float,
        val y: Float,
        val radius: Float,
        val label: String,
        val confirmed: Boolean,
        val cloud: Path,
        val soon: Path,
    )

    private class NameAt(val text: String, val x: Float, val y: Float)

    private var water = Path()
    private var river = Path()
    private var street = Path()
    private var road = Path()
    private var highway = Path()
    private var names = emptyList<NameAt>()
    private var hazards = emptyList<HazardShape>()
    private var route: PathMeasure? = null

    // --- You, eased from one position to the next

    private class Pose(val x: Float, val y: Float, val heading: Float, val along: Float, val scale: Float)

    private var from: Pose? = null
    private var to: Pose? = null
    private var movedAt = 0L
    private var moveMillis = 0L
    private val handler = Handler(Looper.getMainLooper())

    // The screen's own clock stops while the phone is locked, so frames are
    // timed by hand.
    private val step = object : Runnable {
        override fun run() {
            redraw()
            if (SystemClock.uptimeMillis() < movedAt + moveMillis) handler.postDelayed(this, FRAME_MILLIS)
        }
    }

    // --- Data

    /** Takes over what the phone sent; [what] says which part is new. */
    fun update(what: String) {
        val now = CarLink.now
        if (now != null && (originLat.isNaN() || hypot(east(now.lon), south(now.lat)) > MAX_FROM_ORIGIN)) {
            originLat = now.lat
            originLon = now.lon
            perLon = cos(Math.toRadians(now.lat))
            from = null
            to = null
            loadWater()
            loadStreets()
            loadHazards()
            loadRoute()
        }
        if (originLat.isNaN()) return
        when (what) {
            "water" -> loadWater()
            "streets" -> loadStreets()
            "hazards" -> loadHazards()
            "route" -> loadRoute()
            "now" -> if (now != null) moveTo(now)
        }
        redraw()
    }

    private fun east(lon: Double) = ((lon - originLon) * METERS_PER_DEGREE * perLon).toFloat()

    private fun south(lat: Double) = ((originLat - lat) * METERS_PER_DEGREE).toFloat()

    private fun path(points: DoubleArray, start: Int = 0, end: Int = points.size / 2, into: Path = Path()): Path {
        for (i in start until end) {
            val x = east(points[i * 2 + 1])
            val y = south(points[i * 2])
            if (i == start) into.moveTo(x, y) else into.lineTo(x, y)
        }
        return into
    }

    private fun lines(l: CarLines, close: Boolean = false) = Path().also {
        var start = 0
        for (end in l.ends) {
            path(l.points, start, end, it)
            if (close && end > start) it.close()
            start = end
        }
    }

    private fun loadWater() {
        // Neighbouring tiles overlap a little. A path's usual winding rule
        // keeps the overlap wet and, as an island's shore runs the other
        // way round, the islands dry; the even-odd rule would do neither.
        water = CarLink.water?.let { lines(it.areas, close = true) } ?: Path()
        river = CarLink.water?.let { lines(it.lines) } ?: Path()
    }

    private fun loadStreets() {
        val streets = CarLink.streets
        street = streets?.let { lines(it.street) } ?: Path()
        road = streets?.let { lines(it.road) } ?: Path()
        highway = streets?.let { lines(it.highway) } ?: Path()
        names = streets?.names.orEmpty().map { NameAt(it.text, east(it.lon), south(it.lat)) }
    }

    private fun loadHazards() {
        fun closed(points: DoubleArray) = path(points).apply { if (points.isNotEmpty()) close() }
        hazards = CarLink.hazards.map {
            HazardShape(east(it.lon), south(it.lat), it.radius.toFloat(), it.label, it.confirmed, closed(it.cloud), closed(it.soon))
        }
    }

    private fun loadRoute() {
        route = CarLink.route?.takeIf { it.size >= 4 }?.let { PathMeasure(path(it), false) }
    }

    private fun moveTo(now: CarNow) {
        val guiding = now.mode != CarNow.Mode.LOOKING
        val next = Pose(
            x = east(now.lon),
            y = south(now.lat),
            heading = if (guiding) now.heading else 0f,
            along = now.along.toFloat(),
            // Metres from you to the top of the screen: about half a minute
            // of driving, or the neighbourhood when you are only looking.
            scale = if (guiding) 1 / min(1600f, max(350f, (now.kmh ?: 40) * 9f)) else 1 / 1800f,
        )
        val here = pose()
        val at = SystemClock.uptimeMillis()
        // As long as the gap to the last position, so it glides instead of
        // hopping; a jump (a new trip, a lost signal) is shown as one.
        val gap = if (movedAt == 0L) 0 else at - movedAt
        val jump = here == null || hypot(next.x - here.x, next.y - here.y) > 400
        from = here
        to = next
        movedAt = at
        moveMillis = if (jump) 0 else min(1200, max(200, gap))
        handler.removeCallbacks(step)
        handler.post(step)
    }

    private fun pose(): Pose? {
        val a = from
        val b = to ?: return null
        if (a == null || moveMillis == 0L) return b
        val t = min(1f, (SystemClock.uptimeMillis() - movedAt) / moveMillis.toFloat())
        fun mix(x: Float, y: Float) = x + (y - x) * t
        // The short way round: 350 to 10 degrees is a turn of 20.
        val turn = ((b.heading - a.heading) % 360 + 540) % 360 - 180
        return Pose(mix(a.x, b.x), mix(a.y, b.y), a.heading + turn * t, mix(a.along, b.along), mix(a.scale, b.scale))
    }

    // --- The driver's hands

    fun zoomBy(factor: Float) {
        zoom = min(8f, max(0.15f, zoom * factor))
        redraw()
    }

    fun recentre() {
        zoom = 1f
        dragX = 0f
        dragY = 0f
        redraw()
    }

    override fun onScroll(distanceX: Float, distanceY: Float) {
        dragX -= distanceX
        dragY -= distanceY
        redraw()
    }

    override fun onScale(focusX: Float, focusY: Float, scaleFactor: Float) = zoomBy(scaleFactor)

    // --- The surface

    override fun onSurfaceAvailable(container: SurfaceContainer) {
        surface = container.surface
        dp = container.dpi / 160f
        area = Rect(0, 0, container.width, container.height)
        redraw()
    }

    /** The part no control covers; it changes as cards come and go. */
    override fun onVisibleAreaChanged(visibleArea: Rect) {
        area = Rect(visibleArea)
        redraw()
    }

    override fun onSurfaceDestroyed(container: SurfaceContainer) = stop()

    fun stop() {
        handler.removeCallbacks(step)
        surface = null
    }

    private fun redraw() {
        val surface = surface?.takeIf { it.isValid } ?: return
        val canvas = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) surface.lockHardwareCanvas() else surface.lockCanvas(null)
        } catch (_: RuntimeException) {
            return // The car took the surface back a moment ago.
        }
        try {
            draw(canvas, area, dp)
        } finally {
            surface.unlockCanvasAndPost(canvas)
        }
    }

    // --- Drawing

    private val line = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val label = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = font("BarlowCondensed-SemiBold")
        textAlign = Paint.Align.CENTER
        strokeJoin = Paint.Join.ROUND
    }

    /** The app's own face, out of the phone app's files. */
    private fun font(name: String): Typeface = try {
        Typeface.createFromAsset(context.assets, "flutter_assets/assets/fonts/$name.ttf")
    } catch (_: RuntimeException) {
        Typeface.DEFAULT_BOLD
    }

    internal fun draw(canvas: Canvas, area: Rect, dp: Float) {
        canvas.drawColor(colors.land)
        val pose = pose() ?: return
        val now = CarLink.now ?: return
        val guiding = now.mode != CarNow.Mode.LOOKING

        // You sit low on the screen while driving: the road ahead matters.
        val youX = area.exactCenterX() + dragX
        val youY = (if (guiding) area.top + area.height() * 0.72f else area.exactCenterY()) + dragY
        val px = max(1f, area.height() * 0.72f) * pose.scale * zoom
        val toScreen = Matrix().apply {
            setTranslate(-pose.x, -pose.y)
            postRotate(-pose.heading)
            postScale(px, px)
            postTranslate(youX, youY)
        }

        canvas.save()
        canvas.concat(toScreen)
        fun stroke(path: Path, color: Int, width: Float) {
            line.color = color
            // Inside the scaled canvas a width is in metres.
            line.strokeWidth = width * dp / px
            canvas.drawPath(path, line)
        }
        // Under the streets, so that bridges cross it. Only filled: an edge
        // would show where one tile ends and the next begins.
        fill.color = colors.water
        canvas.drawPath(water, fill)
        stroke(river, colors.water, 4f)
        stroke(street, colors.street, 3f)
        stroke(road, colors.road, 5f)
        stroke(highway, colors.highway, 7f)

        for (h in hazards) {
            fill.color = alpha(colors.soon.orInk(), 0x2E)
            canvas.drawPath(h.soon, fill)
            line.pathEffect = DashPathEffect(floatArrayOf(6 * dp / px, 7 * dp / px), 0f)
            stroke(h.soon, alpha(colors.soon.orInk(), 0xB0), 2f)
            line.pathEffect = null
            fill.color = alpha(colors.now.orInk(), 0x66)
            canvas.drawPath(h.cloud, fill)
            canvas.drawCircle(h.x, h.y, h.radius, fill)
        }

        route?.let { road ->
            val ahead = Path()
            road.getSegment(min(pose.along, road.length), road.length, ahead, true)
            stroke(ahead, colors.routeCasing, 14f)
            stroke(ahead, colors.route, 9f)
        }
        canvas.restore()

        // Upright from here on, in pixels.
        val taken = mutableListOf<RectF>()
        if (now.known) (YOU * dp).let { taken += RectF(youX - it, youY - it, youX + it, youY + it) }
        val at = FloatArray(2)
        for (h in hazards) {
            at[0] = h.x
            at[1] = h.y
            toScreen.mapPoints(at)
            mark(canvas, h.label, h.confirmed, at[0], at[1], dp, area, taken)
        }
        var shown = 0
        for (name in names) {
            if (shown == MAX_NAMES) break
            at[0] = name.x
            at[1] = name.y
            toScreen.mapPoints(at)
            if (text(canvas, name.text, at[0], at[1], 15 * dp, area, taken)) shown++
        }

        if (now.known) you(canvas, youX, youY, guiding, dp)
        answer(canvas, now, guiding, area, dp)

        // The streets are OpenStreetMap's, and its licence asks for this.
        label.textAlign = Paint.Align.RIGHT
        label.textSize = 11 * dp
        label.color = alpha(colors.text, 0xB0)
        canvas.drawText("© OpenStreetMap", area.right - 6 * dp, area.bottom - 6 * dp, label)
        label.textAlign = Paint.Align.CENTER
    }

    /** Night vision's fields are nearly black: there the ink marks the spot. */
    private fun Int.orInk() = if (colors === CarColors.night) colors.ink else this

    /** A warning triangle: solid once the report is confirmed, hollow and broken until then. */
    private fun mark(
        canvas: Canvas,
        name: String,
        confirmed: Boolean,
        x: Float,
        y: Float,
        dp: Float,
        area: Rect,
        taken: MutableList<RectF>,
    ) {
        val r = 11 * dp
        if (x < area.left - r || x > area.right + r || y < area.top - r || y > area.bottom + r) return
        val warning = Path().apply {
            moveTo(x, y - r)
            lineTo(x + r, y + r * 0.8f)
            lineTo(x - r, y + r * 0.8f)
            close()
        }
        line.color = colors.halo
        line.strokeWidth = 5 * dp
        canvas.drawPath(warning, line)
        val color = colors.now.orInk()
        fill.color = if (confirmed) color else colors.halo
        canvas.drawPath(warning, fill)
        if (!confirmed) {
            line.color = color
            line.strokeWidth = 2 * dp
            line.pathEffect = DashPathEffect(floatArrayOf(4 * dp, 4 * dp), 0f)
            canvas.drawPath(warning, line)
            line.pathEffect = null
        }
        fill.color = if (confirmed) colors.halo else color
        canvas.drawRoundRect(x - 1.2f * dp, y - r * 0.35f, x + 1.2f * dp, y + r * 0.2f, dp, dp, fill)
        canvas.drawCircle(x, y + r * 0.5f, 1.4f * dp, fill)
        taken += RectF(x - r, y - r, x + r, y + r)
        text(canvas, name, x, y + r + 16 * dp, 16 * dp, area, taken)
    }

    /** False when it would run off the map or over another name. */
    private fun text(canvas: Canvas, words: String, x: Float, y: Float, size: Float, area: Rect, taken: MutableList<RectF>): Boolean {
        label.textSize = size
        val half = label.measureText(words) / 2 + size * 0.3f
        val box = RectF(x - half, y - size, x + half, y + size * 0.35f)
        if (box.left < area.left || box.right > area.right || box.top < area.top || box.bottom > area.bottom) return false
        if (taken.any { RectF.intersects(it, box) }) return false
        taken += box
        label.style = Paint.Style.STROKE
        label.strokeWidth = size * 0.28f
        label.color = colors.halo
        canvas.drawText(words, x, y, label)
        label.style = Paint.Style.FILL
        label.color = colors.text
        canvas.drawText(words, x, y, label)
        return true
    }

    /** An arrow while driving, a dot while only looking. */
    private fun you(canvas: Canvas, x: Float, y: Float, guiding: Boolean, dp: Float) {
        val r = YOU * dp
        val shape = Path()
        if (guiding) {
            shape.moveTo(x, y - r)
            shape.lineTo(x + r * 0.8f, y + r * 0.85f)
            shape.lineTo(x, y + r * 0.45f)
            shape.lineTo(x - r * 0.8f, y + r * 0.85f)
            shape.close()
        } else {
            shape.addCircle(x, y, r * 0.55f, Path.Direction.CW)
        }
        line.color = colors.routeCasing
        line.strokeWidth = 6 * dp
        canvas.drawPath(shape, line)
        fill.color = if (guiding) colors.clear.orInk() else colors.ink
        canvas.drawPath(shape, fill)
    }

    /**
     * The sentence of the phone's panel, along the bottom while driving.
     * Only when it fits: half a warning is worse than the colour alone,
     * which stays as a strip.
     */
    private fun answer(canvas: Canvas, now: CarNow, guiding: Boolean, area: Rect, dp: Float) {
        // When not driving, the car's own card says it.
        if (!guiding) return
        val field = colors.field(now.state)
        var size = 19 * dp
        label.textSize = size
        val room = area.width() - 48 * dp
        val wide = label.measureText(now.headline)
        if (wide > room) size *= max(0.75f, room / wide)
        label.textSize = size
        val fits = label.measureText(now.headline) <= room && area.height() > 150 * dp
        fill.color = field
        if (!fits) {
            canvas.drawRect(area.left.toFloat(), area.bottom - 6 * dp, area.right.toFloat(), area.bottom.toFloat(), fill)
            return
        }
        val half = label.measureText(now.headline) / 2 + 16 * dp
        val bottom = area.bottom - 22 * dp
        val box = RectF(area.exactCenterX() - half, bottom - size * 1.9f, area.exactCenterX() + half, bottom)
        canvas.drawRoundRect(box, 10 * dp, 10 * dp, fill)
        label.color = colors.onField
        canvas.drawText(now.headline, box.centerX(), box.centerY() + size * 0.35f, label)
    }

    private fun alpha(color: Int, alpha: Int) = Color.argb(alpha, Color.red(color), Color.green(color), Color.blue(color))

    private companion object {
        const val METERS_PER_DEGREE = 111_320.0
        const val FRAME_MILLIS = 40L
        const val MAX_NAMES = 7

        /** Half the size of your arrow, which no name may lie under. */
        const val YOU = 15

        /** Further than this the flat-earth sums start to show. */
        const val MAX_FROM_ORIGIN = 150_000f
    }
}
