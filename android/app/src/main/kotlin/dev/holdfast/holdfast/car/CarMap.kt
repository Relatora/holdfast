package dev.holdfast.holdfast.car

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PointF
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Surface
import androidx.car.app.SurfaceCallback
import androidx.car.app.SurfaceContainer
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tan

/**
 * The map behind the car's controls. On the road it is seen from behind you
 * and leans away to the horizon, under the sky of the hour, with the next
 * turn standing on the road as a sign. While you are only looking, or looking
 * over the whole trip, it is flat with north up.
 *
 * It is drawn from the maps already on the phone, so it needs no
 * signal, and it is simpler than the phone's map on purpose: a glance has
 * to be enough. Lines are kept in metres from a fixed point and scaled as
 * they are drawn (see [Ground]), so moving costs no more than standing still.
 */
class CarMap(private val context: Context) : SurfaceCallback {
    var colors: CarColors = CarTheme.GRAPHITE.dusk
        set(value) {
            field = value
            redraw()
        }

    /** What the time is, for the sky. */
    internal var clock: () -> Long = System::currentTimeMillis

    private var surface: Surface? = null
    private var area = Rect()
    private var dp = 1f

    /** Shows the whole trip, north up, instead of where you are. */
    var overview = false
        set(value) {
            field = value
            recentre()
        }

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
        val id: String,
        val kind: String,
        val label: String,
        val confirmed: Boolean,
        /** What you reported, if you can take it back. */
        val mine: String?,
        /** The ground it holds: a circle, and its cloud if it has one. */
        val ground: List<Strand>,
        val soon: List<Strand>,
    )

    private class NameAt(val text: String, val x: Float, val y: Float)

    private var water = emptyList<Strand>()
    private var river = emptyList<Strand>()
    private var street = emptyList<Strand>()
    private var road = emptyList<Strand>()
    private var highway = emptyList<Strand>()
    private var names = emptyList<NameAt>()
    private var hazards = emptyList<HazardShape>()
    private var route: RoadLine? = null

    /** The other ways there, by where they turn off your road. */
    private var ways = emptyList<Way>()

    private class Way(val road: RoadLine, val fork: Float, val label: String)

    /** Where their tags are on the screen, to be pressed. */
    internal var tags = emptyList<RectF>()
        private set

    /** What you reported, where its mark is on the screen, to be pressed too. */
    internal class Mine(val id: String, val title: String, val box: RectF)

    internal var mine = emptyList<Mine>()
        private set

    /** Told which of your own reports was pressed. */
    internal var onMine: (Mine) -> Unit = {}

    /** How far along the road its stops are, and where they and the end are. */
    private var stops = DoubleArray(0)
    private var ends = emptyList<PointF>()

    /** How far along the road its signs are, and which they are. */
    private var signs = emptyList<Pair<Float, RoadSign>>()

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
            val now = SystemClock.uptimeMillis()
            if (now < movedAt + moveMillis || cheer != null) handler.postDelayed(this, FRAME_MILLIS)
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
            loadWays()
        }
        if (originLat.isNaN()) return
        when (what) {
            "water" -> loadWater()
            "streets" -> loadStreets()
            "hazards" -> {
                loadHazards()
                scenes.keep(hazards.mapTo(mutableSetOf()) { it.kind })
            }
            "route" -> loadRoute()
            "ways" -> loadWays()
            "now" -> if (now != null) moveTo(now)
        }
        redraw()
    }

    private fun east(lon: Double) = ((lon - originLon) * METERS_PER_DEGREE * perLon).toFloat()

    private fun south(lat: Double) = ((originLat - lat) * METERS_PER_DEGREE).toFloat()

    /** The points from [start] to [end] of [points], in metres. */
    private fun strand(points: DoubleArray, start: Int = 0, end: Int = points.size / 2) =
        Strand(FloatArray((end - start) * 2) { i ->
            val at = start + i / 2
            if (i % 2 == 0) east(points[at * 2 + 1]) else south(points[at * 2])
        })

    private fun strands(l: CarLines): List<Strand> {
        var start = 0
        return l.ends.toList().mapNotNull { end ->
            (if (end - start > 1) strand(l.points, start, end) else null).also { start = end }
        }
    }

    private fun lines(l: CarLines?) = l?.let(::strands).orEmpty().flatMap { it.chopped(PIECE) }

    private fun loadWater() {
        water = CarLink.water?.let { strands(it.areas) }.orEmpty()
        river = lines(CarLink.water?.lines)
    }

    private fun loadStreets() {
        val streets = CarLink.streets
        street = lines(streets?.street)
        road = lines(streets?.road)
        highway = lines(streets?.highway)
        names = streets?.names.orEmpty().map { NameAt(it.text, east(it.lon), south(it.lat)) }
    }

    private fun loadHazards() {
        fun shape(points: DoubleArray) = if (points.size < 6) emptyList() else listOf(strand(points))
        hazards = CarLink.hazards.map {
            val x = east(it.lon)
            val y = south(it.lat)
            val radius = it.radius.toFloat()
            val circle = Strand(FloatArray(96) { i ->
                val turn = i / 2 * 2 * Math.PI.toFloat() / 48
                if (i % 2 == 0) x + radius * cos(turn) else y + radius * sin(turn)
            })
            HazardShape(x, y, it.id, it.kind, it.label, it.confirmed, it.mine, shape(it.cloud) + circle, shape(it.soon))
        }
    }

    private fun loadRoute() {
        val way = CarLink.route?.takeIf { it.line.size >= 4 }
        route = way?.line?.let(::roadLine)
        stops = way?.stops ?: DoubleArray(0)
        signs = way?.signs.orEmpty().flatMap { (sign, at) -> at.map { it.toFloat() to sign } }.sortedBy { it.first }
        ends = way?.places?.let { at -> List(at.size / 2) { PointF(east(at[it * 2 + 1]), south(at[it * 2])) } }.orEmpty()
    }

    private fun roadLine(line: DoubleArray): RoadLine {
        // On a long road the flat metres of the map drift from the real
        // ones, and the phone counts in those.
        val along = FloatArray(line.size / 2)
        for (i in 1 until along.size) {
            val east = (line[i * 2 + 1] - line[i * 2 - 1]) * cos(Math.toRadians(line[i * 2]))
            along[i] = along[i - 1] + (hypot(line[i * 2] - line[i * 2 - 2], east) * REAL_METERS_PER_DEGREE).toFloat()
        }
        return RoadLine(strand(line).points, along)
    }

    private fun loadWays() {
        ways = CarLink.ways.filter { it.line.size >= 4 }.map {
            Way(roadLine(it.line), it.fork.toFloat(), it.label)
        }
    }

    private fun moveTo(now: CarNow) {
        val guiding = now.mode != CarNow.Mode.LOOKING
        val next = Pose(
            x = east(now.lon),
            y = south(now.lat),
            heading = if (guiding) now.heading else 0f,
            along = now.along.toFloat(),
            // Metres in most of the screen's height: about half a minute of
            // driving, closing in on the next turn; or the neighbourhood when
            // you are only looking.
            scale = if (guiding) 1 / reach(now) else 1 / 1800f,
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

    // --- The thank-you for a report

    private class Cheer(val kind: String, val at: Long)

    private var cheer: Cheer? = null

    /** Shows what was reported, large, for a moment: [kind] as [CarIcons] knows it. */
    fun cheer(kind: String) {
        cheer = Cheer(kind, SystemClock.uptimeMillis())
        handler.removeCallbacks(step)
        handler.post(step)
    }

    private fun reach(now: CarNow): Float {
        val turn = now.next?.meters?.toFloat() ?: Float.MAX_VALUE
        return min((now.kmh ?: 40) * 13f, turn + 200).coerceIn(400f, 1400f)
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

    /** A tag that is pressed is the way you go; a report of yours can be taken back. */
    override fun onClick(x: Float, y: Float) {
        val way = tagAt(x, y)
        val report = mineAt(x, y)
        when {
            report != null && (way == null || report.box.from(x, y) < tags[way].from(x, y)) -> onMine(report)
            way != null -> CarLink.ask("takeWay", way) {}
        }
    }

    /** Which way's tag was meant. */
    internal fun tagAt(x: Float, y: Float): Int? =
        tags.indices.filter { tags[it].meant(x, y) }.minByOrNull { tags[it].from(x, y) }

    /** Which of your own reports was meant. */
    internal fun mineAt(x: Float, y: Float): Mine? = mine.filter { it.box.meant(x, y) }.minByOrNull { it.box.from(x, y) }

    private fun RectF.from(x: Float, y: Float) = hypot(x - centerX(), y - centerY())

    /** A finger in a moving car needs more room than what it presses takes up. */
    private fun RectF.meant(x: Float, y: Float) = !isEmpty &&
        abs(x - centerX()) <= max(width(), TOUCH * dp) / 2 &&
        abs(y - centerY()) <= max(height(), TOUCH * dp) / 2

    override fun onScale(focusX: Float, focusY: Float, scaleFactor: Float) = zoomBy(scaleFactor)

    /** Pan, zoom and back to you: beside the map on every screen that has one. */
    fun actions(): ActionStrip = ActionStrip.Builder()
        .addAction(Action.PAN)
        .addAction(Action.Builder().setIcon(CarIcons.zoomIn).setOnClickListener { zoomBy(1.6f) }.build())
        .addAction(Action.Builder().setIcon(CarIcons.zoomOut).setOnClickListener { zoomBy(1 / 1.6f) }.build())
        .addAction(Action.Builder().setIcon(CarIcons.recentre).setOnClickListener { recentre() }.build())
        .build()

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
        handler.removeCallbacks(nextFrame)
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
        handler.removeCallbacks(nextFrame)
        if (alive && signsShown) handler.postDelayed(nextFrame, HazardScenes.FRAME_MILLIS)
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

    /** What nothing may be drawn over: you, the sign you come to, your speed. For the tests. */
    internal var kept = emptyList<RectF>()
        private set

    /**
     * How large signs and lettering are. The car may give the music part of
     * the screen, and what is left is a small map rather than a corner of a
     * large one.
     */
    private fun fit(area: Rect, dp: Float) =
        min(area.width() / (FULL_WIDTH * dp), area.height() / (FULL_HEIGHT * dp)).coerceIn(SMALLEST, 1f)

    /** [screenDp] is how many pixels of this screen make a dp. */
    internal fun draw(canvas: Canvas, area: Rect, screenDp: Float) {
        val fit = fit(area, screenDp)
        val dp = screenDp * fit
        canvas.drawColor(colors.land)
        val you = pose() ?: return
        val now = CarLink.now ?: return
        val whole = if (overview) whole(area, dp) else null
        val guiding = now.mode != CarNow.Mode.LOOKING && whole == null
        val pose = whole ?: you

        val px = max(1f, area.height() * 0.72f) * pose.scale * zoom
        // Dragging moves what the view is about, the way the ground lies.
        val heading = Math.toRadians(pose.heading.toDouble())
        val right = -dragX / px
        val ahead = dragY / px
        val x = pose.x + right * cos(heading).toFloat() + ahead * sin(heading).toFloat()
        val y = pose.y + right * sin(heading).toFloat() - ahead * cos(heading).toFloat()
        val tilt = if (guiding) Tilt(area, canvas.width, canvas.height, x, y, pose.heading, px) else null
        val ground = tilt ?: Flat(area, canvas.width, canvas.height, x, y, px)

        // Neighbouring tiles overlap a little. A path's usual winding rule
        // keeps the overlap wet and, as an island's shore runs the other way
        // round, the islands dry; the even-odd rule would do neither.
        // Under the streets, so that bridges cross it. Only filled: an edge
        // would show where one tile ends and the next begins.
        fill(canvas, ground, water, colors.water)
        // Seen from behind, the near ground is close by: lines are broader.
        val broad = if (tilt == null) 1f else 1.9f * sqrt(px / dp).coerceIn(0.6f, 1.2f)
        lines(canvas, ground, river, colors.water, 4 * dp * broad)
        lines(canvas, ground, street, colors.street, 3 * dp * broad)
        lines(canvas, ground, road, colors.road, 5 * dp * broad)
        lines(canvas, ground, highway, colors.highway, 7 * dp * broad)

        for (h in hazards) {
            fill(canvas, ground, h.soon, alpha(colors.warning, 0x2E))
            line.pathEffect = DashPathEffect(floatArrayOf(6 * dp, 7 * dp), 0f)
            line.color = alpha(colors.warning, 0xB0)
            line.strokeWidth = 2 * dp
            canvas.drawPath(shape, line)
            line.pathEffect = null
            for (part in h.ground) fill(canvas, ground, listOf(part), alpha(colors.danger, 0x66))
        }

        route?.let { road ->
            if (!guiding && whole == null) return@let // Planned, and not being looked at.
            val from = if (now.mode == CarNow.Mode.LOOKING) 0f else min(you.along, road.length)
            val next = stops.firstOrNull { it > from + 1 }?.toFloat() ?: road.length
            if (now.mode == CarNow.Mode.GUIDING) for (other in ways) {
                // Counted from where it turns off, so you are that far before its start.
                val here = from - other.fork
                way(canvas, ground, other.road, here, 0f, other.road.length, colors.routeCasing, 11 * dp * broad)
                way(canvas, ground, other.road, here, 0f, other.road.length, colors.later, 7 * dp * broad)
            }
            fun way(start: Float, end: Float, color: Int, width: Float) = way(canvas, ground, road, from, start, end, color, width * dp * broad)
            // After the next stop it is another drive: there, but quieter.
            if (next < road.length) {
                way(next, road.length, colors.routeCasing, 11f)
                way(next, road.length, colors.later, 6f)
            }
            way(from, next, colors.routeCasing, 14f)
            way(from, next, colors.route, 9f)
            for (jam in CarLink.traffic) {
                val start = max(from, jam.from)
                val end = min(jam.to, road.length)
                if (end - start < 1) continue
                val wide = if (start < next) 9f else 6f
                val bad = jam.kind >= CarTraffic.Kind.STANDING
                way(start, end, if (bad) colors.standing else colors.slow, wide)
                when (jam.kind) {
                    CarTraffic.Kind.WORKS -> {}
                    CarTraffic.Kind.CLOSED -> barrier(canvas, ground, road, from, start, end, wide * dp * broad)
                    else -> cars(canvas, ground, road, start, end, bad, wide * dp * broad)
                }
            }
        }
        tilt?.let { sky(canvas, it, pose.heading, dp) }

        // What stands on the ground, upright: in pixels from here on.
        val taken = mutableListOf<RectF>()
        // Nothing is written in the sky.
        val room = Rect(area).apply { if (tilt != null) top = max(top, tilt.horizon.toInt()) }
        /** Where [px], [py] is on the screen and how large, or null if it isn't. */
        fun spot(px: Float, py: Float): Spot? {
            val a = ground.ahead(px, py)
            val r = ground.right(px, py)
            if (a <= ground.near || !ground.sees(r, a, 0f)) return null
            return Spot(ground.screenX(r, a), ground.screenY(a), ground.size(a) / ground.scale)
        }
        val here = spot(you.x, you.y)?.takeIf { now.known }
        if (here != null) {
            val r = (if (whole != null) 14 else if (guiding) 26 else YOU) * dp
            // Seen from behind, a vehicle stands up from the road it is on.
            taken += RectF(here.x - r, here.y - (if (guiding) 1.45f else 1f) * r, here.x + r, here.y + r)
        }
        val warning = now.sign?.takeIf { guiding }?.let { it to warning(it, area, dp) }
        if (warning != null) taken += warning.second
        val speed = now.speed?.takeIf { guiding }
        val gauge = speed?.let { gauge(it, area, dp) }
        if (gauge != null) taken += gauge
        kept = taken.toList()
        val yours = mutableListOf<Mine>()
        alive = mayMove()
        signsShown = false
        for (h in hazards) {
            val at = spot(h.x, h.y) ?: continue
            if (at.size <= TOO_FAR) continue
            val box = mark(canvas, h, at.x, at.y, dp, room, taken) ?: continue
            signsShown = true
            if (h.mine != null) yours += Mine(h.id, h.mine, box)
        }
        mine = yours
        if (guiding) {
            val turn = now.next?.takeIf { it.kind !in NO_SIGN }
            val at = turn?.let { route?.run { spot(x(you.along + it.meters.toFloat()), y(you.along + it.meters.toFloat())) } }
            if (at != null && at.size > TOO_FAR) gate(canvas, turn.kind, at, dp, taken)
        }
        if (now.mode == CarNow.Mode.GUIDING && guiding) {
            val road = route
            val ahead = signs.filter { it.first >= you.along - 5 && it.first <= you.along + SIGNS_AHEAD }.take(MAX_SIGNS)
            if (road != null) for ((along, sign) in ahead) {
                val at = spot(road.x(along), road.y(along))?.takeIf { it.size > TOO_FAR } ?: continue
                val unit = dp * at.upright()
                // Beside the road: on it stands the sign of the next turn.
                roadSign(canvas, sign, at.x + 44 * unit, at.y, unit, taken)
            }
        }
        if (guiding || whole != null) {
            ends.forEachIndexed { i, end ->
                if (i < stops.size && now.mode != CarNow.Mode.LOOKING && stops[i] <= you.along) return@forEachIndexed
                val at = spot(end.x, end.y)?.takeIf { it.size > TOO_FAR } ?: return@forEachIndexed
                pin(canvas, if (i < stops.size) "${i + 1}" else null, at.x, at.y, dp * at.upright(), taken)
            }
        }
        tags = if (!guiding || now.mode != CarNow.Mode.GUIDING) emptyList() else ways.map { way ->
            // Near where it turns off, or the next place along it with room.
            TAG_METERS.filter { it <= way.road.length / 2 || it == TAG_METERS.last() }.firstNotNullOfOrNull {
                val along = min(it, way.road.length / 2)
                val at = spot(way.road.x(along), way.road.y(along))?.takeIf { spot -> spot.size > TOO_FAR }
                at?.let { tag(canvas, way.label, at, dp, room, taken) }
            } ?: RectF()
        }
        var shown = 0
        val most = ceil(MAX_NAMES * fit).toInt()
        // Fewer of them on a small map, but none too small to read.
        val lettering = 15 * max(dp, screenDp * 0.8f)
        for (name in names) {
            if (shown == most) break
            val at = spot(name.x, name.y)?.takeIf { it.size > 0.3f } ?: continue
            if (text(canvas, name.text, at.x, at.y, lettering * (if (tilt == null) 1f else at.size.coerceIn(0.95f, 1.3f)), room, taken)) shown++
        }

        if (here != null) {
            val vehicle = CarLink.vehicle
            if (tilt != null && vehicle != null) {
                val red = colors.sky == Sky.RED
                val picture = vehicle.picture(VEHICLE * dp, sin(tilt.slope), cos(tilt.slope), red)
                val r = picture.width / 2f * here.size.coerceAtMost(1.6f)
                canvas.drawBitmap(picture, null, RectF(here.x - r, here.y - r, here.x + r, here.y + r), smooth)
            } else {
                you(canvas, here.x, here.y, guiding, dp)
            }
        }

        if (gauge != null) gauge(canvas, speed, gauge, dp)
        if (warning != null) warning(canvas, warning.first, warning.second, dp)
        cheer?.let { cheer(canvas, it, area, dp, here) }

        // The streets are OpenStreetMap's, and its licence asks for this.
        label.textAlign = Paint.Align.RIGHT
        label.textSize = 11 * max(dp, screenDp * 0.8f)
        label.color = alpha(colors.text, 0xB0)
        canvas.drawText("© OpenStreetMap", area.right - 6 * dp, area.bottom - 6 * dp, label)
        label.textAlign = Paint.Align.CENTER
    }

    /** A place on the screen, and how large things are there: 1 where you are. */
    private class Spot(val x: Float, val y: Float, val size: Float) {
        /** Signs far away stay large enough to read, and near ones don't block the view. */
        fun upright() = (size * 1.15f).coerceIn(0.65f, 1.2f)
    }

    /** What is being drawn: one path, used again, as every frame has many. */
    private val shape = Path()
    private val bands = Array(6) { Path() }
    private val smooth = Paint(Paint.FILTER_BITMAP_FLAG)

    /** Fills [areas], and leaves their outline in [shape]. */
    private fun fill(canvas: Canvas, ground: Ground, areas: List<Strand>, color: Int) {
        shape.rewind()
        for (area in areas) if (ground.sees(area)) ground.ring(area.points, shape)
        fill.color = color
        canvas.drawPath(shape, fill)
    }

    /** Lines [width] pixels wide where you are, and thinner the further away. */
    private fun lines(canvas: Canvas, ground: Ground, lines: List<Strand>, color: Int, width: Float) {
        for (band in bands) band.rewind()
        for (one in lines) {
            if (!ground.sees(one)) continue
            val size = ground.size(max(ground.ahead(one.x, one.y), ground.near)) / ground.scale
            ground.line(one.points, bands[min(bands.size - 1, (size * BANDS).toInt())])
        }
        line.color = color
        bands.forEachIndexed { i, band ->
            if (band.isEmpty) return@forEachIndexed
            // Flat, everything is in the band of size 1, which is [width] wide.
            line.strokeWidth = max(1f, width * (i + 0.5f) / (BANDS.toInt() + 0.5f))
            canvas.drawPath(band, line)
        }
    }

    /**
     * Your road from [start] to [end] metres along it, far pieces first: each
     * is as wide as it looks from [here].
     */
    private fun way(canvas: Canvas, ground: Ground, road: RoadLine, here: Float, start: Float, end: Float, color: Int, width: Float) {
        line.color = color
        if (ground !is Tilt) {
            shape.rewind()
            ground.line(road.part(start, end), shape)
            line.strokeWidth = width
            canvas.drawPath(shape, line)
            return
        }
        for (i in 0 until CUTS.size - 1) {
            val a = max(start, here + CUTS[i + 1] * ground.behind)
            val b = min(end, here + CUTS[i] * ground.behind)
            if (b <= a) continue
            val part = road.part(a, b)
            val middle = (a + b) / 2
            // The road may turn round: how far away it is, not how far along.
            val away = max(ground.near * 0.8f, ground.ahead(road.x(middle), road.y(middle)))
            shape.rewind()
            ground.line(part, shape)
            line.strokeWidth = max(2f, width * ground.size(away) / ground.scale)
            canvas.drawPath(shape, line)
        }
    }

    /**
     * The cars on a slow stretch of your road, as dots: some way apart they
     * still move, bumper to bumper they don't. That tells it without telling
     * the colours apart. They keep their places on the ground, so they come
     * towards you as the road does.
     */
    private fun cars(canvas: Canvas, ground: Ground, road: RoadLine, start: Float, end: Float, standing: Boolean, width: Float) {
        // About this far apart on the screen where you are. In doubling steps
        // of metres, as they would crawl along the road if it went evenly.
        val apart = width * (if (standing) 0.8f else 2.4f) / ground.scale
        val step = 2f.pow(log2(apart).roundToInt())
        fill.color = if (standing) colors.standingCars else colors.slowCars
        var at = ceil(start / step) * step
        // Far off they run together, and the road's colour has to do.
        while (at < end) {
            val x = road.x(at)
            val y = road.y(at)
            val ahead = ground.ahead(x, y)
            val right = ground.right(x, y)
            if (ahead > ground.near && ground.sees(right, ahead, 0f)) {
                val size = ground.size(ahead) / ground.scale
                val radius = width * 0.27f * size
                if (radius > 1) canvas.drawCircle(ground.screenX(right, ahead), ground.screenY(ahead), radius, fill)
            }
            at += step
        }
    }

    /** The stripes of a barrier along a closed stretch of your road. They keep their places as [cars] do. */
    private fun barrier(canvas: Canvas, ground: Ground, road: RoadLine, from: Float, start: Float, end: Float, width: Float) {
        val step = 2f.pow(log2(width * 2.6f / ground.scale).roundToInt())
        var at = ceil(start / step) * step
        while (at < end) {
            val ahead = ground.ahead(road.x(at), road.y(at))
            val right = ground.right(road.x(at), road.y(at))
            if (ahead > ground.near && ground.sees(right, ahead, step) && width * ground.size(ahead) / ground.scale > 2) {
                way(canvas, ground, road, from, at, min(end, at + step / 2), colors.standingCars, width * 0.6f)
            }
            at += step
        }
    }

    // --- The sky

    private var painted: Any? = null
    private val air = Paint()
    private val mist = Paint()

    /** The sky, with which way you are heading on the horizon, and the haze under it. */
    private fun sky(canvas: Canvas, tilt: Tilt, heading: Float, dp: Float) {
        val wide = canvas.width.toFloat()
        val horizon = tilt.horizon
        val now = CarLink.now ?: return
        val dark = if (colors.night == null) 0f else Sky.darkness(now.lat, now.lon, clock())
        val sky = colors.night?.let { colors.sky.towards(it, dark) } ?: colors.sky
        val deep = horizon + 0.14f * (canvas.height - horizon)
        if (painted != Triple(sky, horizon, deep)) {
            painted = Triple(sky, horizon, deep)
            air.shader = LinearGradient(0f, 0f, 0f, horizon, sky.top, sky.bottom, Shader.TileMode.CLAMP)
            mist.shader = LinearGradient(0f, horizon, 0f, deep, sky.haze, alpha(sky.haze, 0), Shader.TileMode.CLAMP)
        }
        canvas.drawRect(0f, horizon, wide, deep, mist)
        canvas.drawRect(0f, 0f, wide, horizon, air)

        /** Where a compass direction is on the horizon, or null when it is not ahead. */
        fun at(degrees: Float): Float? {
            val off = ((degrees - heading) % 360 + 540) % 360 - 180
            return if (abs(off) > 50) null else tilt.middle + tilt.eye * tan(Math.toRadians(off.toDouble())).toFloat()
        }
        if (dark > 0.5f) {
            for (i in 0 until 90) {
                val x = at(i * 137.5f % 360) ?: continue
                fill.color = alpha(colors.text, ((dark - 0.5f) * 2 * (60 + i % 5 * 32)).toInt())
                canvas.drawCircle(x, i * 53 % 100 / 100f * (horizon - 24 * dp), (if (i % 7 == 0) 1.3f else 0.8f) * dp, fill)
            }
        }
        label.textSize = 15 * dp
        for (i in 0 until 24) {
            val x = at(i * 15f) ?: continue
            val named = i % 3 == 0
            fill.color = alpha(colors.text, if (named) 0xE6 else 0x80)
            canvas.drawRect(x - 0.8f * dp, horizon - (if (named) 13 else 10) * dp, x + 0.8f * dp, horizon - 5 * dp, fill)
            if (named) halo(canvas, COMPASS[i / 3], x, horizon - 17 * dp, 15 * dp)
        }
    }

    /** The next turn, standing on the road as a sign you drive up to. */
    private fun gate(canvas: Canvas, turn: String, at: Spot, dp: Float, taken: MutableList<RectF>) {
        val unit = dp * at.upright()
        val r = 24 * unit
        val middle = at.y - 38 * unit
        for ((color, more) in listOf(colors.routeCasing to 3 * unit, colors.route to 0f)) {
            line.color = color
            line.strokeWidth = 3.5f * unit + 2 * more
            canvas.drawLine(at.x, at.y, at.x, middle, line)
            shape.rewind()
            shape.moveTo(at.x, middle - r)
            shape.lineTo(at.x + r, middle)
            shape.lineTo(at.x, middle + r)
            shape.lineTo(at.x - r, middle)
            shape.close()
            line.strokeWidth = 2 * more
            if (more > 0) canvas.drawPath(shape, line)
            fill.color = color
            canvas.drawPath(shape, fill)
        }
        canvas.save()
        val size = 1.5f * r / CarIcons.ARROW
        canvas.translate(at.x - CarIcons.ARROW * size / 2, middle - CarIcons.ARROW * size / 2)
        canvas.scale(size, size)
        CarIcons.arrow(canvas, turn, colors.routeCasing)
        canvas.restore()
        taken += RectF(at.x - r, middle - r, at.x + r, at.y)
    }

    /** Whether everything has to be red, for eyes used to the dark. */
    private val red get() = colors.sky == Sky.RED
    private val signWhite get() = if (red) colors.halo else 0xFFFFFFFF.toInt()
    private val signBlack get() = if (red) colors.text else 0xFF14171A.toInt()
    private val signRed get() = if (red) colors.danger else 0xFFC4122F.toInt()

    /**
     * A sign on its post, unless something nearer is
     * in front of it. They differ in shape, not only in colour.
     */
    private fun roadSign(canvas: Canvas, sign: RoadSign, x: Float, y: Float, dp: Float, taken: MutableList<RectF>) {
        val middle = y - 38 * dp
        val half = (if (sign == RoadSign.LIGHT) 12 else 20) * dp
        val head = RectF(x - half, middle - 21 * dp, x + half, middle + 21 * dp)
        val hidden = taken.any {
            val both = RectF()
            both.setIntersect(it, head) && both.width() * both.height() > 0.3f * head.width() * head.height()
        }
        if (hidden) return
        taken += head
        line.color = signWhite
        line.strokeWidth = 6 * dp
        canvas.drawLine(x, y, x, middle, line)
        line.color = signBlack
        line.strokeWidth = 3 * dp
        canvas.drawLine(x, y, x, middle, line)
        face(canvas, sign, x, middle, dp)
    }

    /** The sign itself, around [x], [middle]. */
    private fun face(canvas: Canvas, sign: RoadSign, x: Float, middle: Float, dp: Float) = when (sign) {
        RoadSign.LIGHT -> {
            for ((color, more) in listOf(signWhite to 1.8f * dp, signBlack to 0f)) {
                fill.color = color
                val case = RectF(x - 10 * dp - more, middle - 20 * dp - more, x + 10 * dp + more, middle + 20 * dp + more)
                canvas.drawRoundRect(case, 6 * dp + more, 6 * dp + more, fill)
            }
            // All three lit: which one is, nobody has told us.
            LAMPS.forEachIndexed { i, lamp ->
                fill.color = if (red) colors.halo else lamp
                canvas.drawCircle(x, middle + (i - 1) * 12.5f * dp, 4.8f * dp, fill)
            }
        }
        RoadSign.STOP -> {
            for ((color, radius) in listOf(signBlack to 19f, signWhite to 17.4f, signRed to 15.2f)) {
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
            label.color = signWhite
            canvas.drawText("STOP", x, middle + 5 * dp, label)
        }
        // The crossed boards that stand at a railway nearly everywhere.
        RoadSign.RAIL -> {
            val boards = listOf(Triple(signBlack, 13f, 18.2f), Triple(signWhite, 10.6f, 17f), Triple(signRed, 8.4f, 15.8f), Triple(signWhite, 4.6f, 13.6f))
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

    /** Where the warning for [sign] goes: the corner across from your speed. */
    private fun warning(sign: CarNow.SignAhead, area: Rect, dp: Float): RectF {
        label.textSize = 20 * dp
        val words = label.measureText(sign.kind.title)
        label.textSize = 40 * dp
        val wide = 84 * dp + max(words, label.measureText(far(sign.meters))) + 18 * dp
        val left = area.left + 12 * dp
        val top = area.top + 12 * dp
        val box = RectF(left, top, left + wide, top + 80 * dp)
        // Traffic lights are worth a glance, not a shout.
        if (sign.kind == RoadSign.LIGHT) box.set(left, top, left + wide * NUDGE, top + 80 * dp * NUDGE)
        return box
    }

    /** As the turns are told on this screen. */
    private fun far(meters: Double) = if (meters < 15) "Here" else CarFormat.spoken(meters).removePrefix("in ")

    /** The sign you are about to come to, large. */
    private fun warning(canvas: Canvas, sign: CarNow.SignAhead, box: RectF, screen: Float) {
        val light = sign.kind == RoadSign.LIGHT
        val dp = if (light) screen * NUDGE else screen
        val ground = when {
            light -> if (red) 0xFF2A0500.toInt() else 0xFF2B333B.toInt()
            red || sign.kind == RoadSign.STOP -> signRed
            else -> 0xFFFFC52E.toInt()
        }
        val ink = when {
            // In night vision the others are dark on red. This plate is dark itself.
            light -> if (red) colors.text else signWhite
            red || sign.kind == RoadSign.STOP -> signWhite
            else -> signBlack
        }
        fill.color = ground
        canvas.drawRoundRect(box, 18 * dp, 18 * dp, fill)
        face(canvas, sign.kind, box.left + 42 * dp, box.centerY(), 1.55f * dp)
        label.textAlign = Paint.Align.LEFT
        write(canvas, sign.kind.title, box.left + 84 * dp, box.top + 27 * dp, 20 * dp, ink)
        write(canvas, far(sign.meters), box.left + 84 * dp, box.top + 65 * dp, 40 * dp, ink)
        label.textAlign = Paint.Align.CENTER
    }

    /**
     * What you reported, in a large bubble that lands, gets its tick, and
     * drops onto the map where you are.
     */
    private fun cheer(canvas: Canvas, cheer: Cheer, area: Rect, dp: Float, here: Spot?) {
        val t = (SystemClock.uptimeMillis() - cheer.at) / CHEER_MILLIS
        if (t >= 1) {
            this.cheer = null
            return
        }
        val still = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !ValueAnimator.areAnimatorsEnabled()
        fun part(from: Float, to: Float) = if (still) 1f else ((t - from) / (to - from)).coerceIn(0f, 1f)
        fun landing(x: Float) = 1 + 2.7f * (x - 1) * (x - 1) * (x - 1) + 1.7f * (x - 1) * (x - 1)
        val leaving = if (still) 0f else part(0.68f, 1f).let { it * it * it }
        val startX = area.exactCenterX()
        val startY = area.top + area.height() * 0.42f
        val x = startX + ((here?.x ?: startX) - startX) * leaving
        val y = startY + ((here?.y ?: startY) - startY) * leaving
        val r = min(70 * dp, area.height() * 0.22f)
        if (!still) for (ring in listOf(part(0.08f, 0.55f), part(0.18f, 0.66f))) {
            if (ring <= 0f || ring >= 1f) continue
            line.color = alpha(colors.danger, (190 * (1 - ring)).toInt())
            line.strokeWidth = 10 * dp * (1 - ring) + 1
            canvas.drawCircle(startX, startY, r * (0.9f + 0.9f * ring), line)
        }
        canvas.save()
        canvas.translate(x, y)
        val size = max(0.001f, landing(part(0f, 0.24f)) * (1 - 0.86f * leaving))
        canvas.scale(size, size)
        fill.color = colors.halo
        canvas.drawCircle(0f, 0f, r, fill)
        fill.color = HazardSigns.rim(colors)
        canvas.drawCircle(0f, 0f, r * 0.96f, fill)
        when (val sign = RoadSign.named(cheer.kind)) {
            null -> scene(canvas, cheer.kind, 0f, 0f, r * 0.92f)
            else -> face(canvas, sign, 0f, 0f, r / 26)
        }
        val tick = max(0.001f, landing(part(0.2f, 0.38f)))
        canvas.translate(r * 0.72f, r * 0.72f)
        canvas.scale(tick, tick)
        fill.color = colors.halo
        canvas.drawCircle(0f, 0f, r * 0.36f, fill)
        fill.color = colors.button
        canvas.drawCircle(0f, 0f, r * 0.3f, fill)
        line.color = colors.onButton
        line.strokeWidth = r * 0.08f
        canvas.drawLine(-r * 0.13f, 0f, -r * 0.03f, r * 0.11f, line)
        canvas.drawLine(-r * 0.03f, r * 0.11f, r * 0.15f, -r * 0.1f, line)
        canvas.restore()
    }

    /** Where your speed goes, with the limit's sign beside it: the corner by the road. */
    private fun gauge(speed: CarNow.Speed, area: Rect, dp: Float): RectF {
        val wide = (if (speed.limit == null) 84 else 84 + 66) * dp
        val left = area.left + 12 * dp
        val bottom = area.bottom - 12 * dp
        return RectF(left, bottom - 84 * dp, left + wide, bottom)
    }

    private fun gauge(canvas: Canvas, speed: CarNow.Speed, box: RectF, dp: Float) {
        fill.color = colors.halo
        canvas.drawRoundRect(box, 18 * dp, 18 * dp, fill)
        val middle = box.centerY()
        if (speed.limit != null) {
            val x = box.left + 40 * dp
            fill.color = signWhite
            if (speed.plate) {
                val plate = RectF(x - 29 * dp, middle - 35 * dp, x + 29 * dp, middle + 35 * dp)
                canvas.drawRoundRect(plate, 8 * dp, 8 * dp, fill)
                plate.inset(3.5f * dp, 3.5f * dp)
                line.color = signBlack
                line.strokeWidth = 2 * dp
                canvas.drawRoundRect(plate, 5 * dp, 5 * dp, line)
                write(canvas, if (speed.unit == "mph") "LIMIT" else "MAX", x, middle - 13 * dp, 16 * dp, signBlack)
                write(canvas, "${speed.limit}", x, middle + 23 * dp, 40 * dp, signBlack)
            } else {
                canvas.drawCircle(x, middle, 33 * dp, fill)
                line.color = signRed
                line.strokeWidth = 7 * dp
                canvas.drawCircle(x, middle, 29 * dp, line)
                write(canvas, "${speed.limit}", x, middle + 11 * dp, 32 * dp, signBlack)
            }
        }
        val x = box.right - 42 * dp
        if (speed.over) {
            fill.color = signRed
            canvas.drawRoundRect(RectF(x - 37 * dp, box.top + 5 * dp, x + 37 * dp, box.bottom - 5 * dp), 14 * dp, 14 * dp, fill)
        }
        val color = if (speed.over) signWhite else colors.text
        write(canvas, "${speed.now}", x, middle + 10 * dp, 48 * dp, color)
        write(canvas, speed.unit, x, middle + 29 * dp, 17 * dp, color)
    }

    private fun write(canvas: Canvas, words: String, x: Float, y: Float, size: Float, color: Int) {
        label.textSize = size
        label.color = color
        canvas.drawText(words, x, y, label)
    }

    /**
     * A hazard's sign: its picture in its own colour, on a point that touches
     * the spot. Hollow and broken until the report is confirmed. Where it is,
     * or null when that is off the map.
     */
    private fun mark(
        canvas: Canvas,
        hazard: HazardShape,
        x: Float,
        y: Float,
        dp: Float,
        area: Rect,
        taken: MutableList<RectF>,
    ): RectF? {
        val r = 18 * dp
        val middle = y - 28 * dp
        if (x < area.left - r || x > area.right + r || y < area.top || y > area.bottom + 2.5f * r) return null
        fun sign(more: Float) = Path().apply {
            val round = r + more
            // Open at the bottom, where the two sides run to the point.
            arcTo(x - round, middle - round, x + round, middle + round, 125f, 290f, true)
            lineTo(x, y + 1.4f * more)
            close()
        }
        val color = HazardSigns.color(hazard.kind, colors)
        fill.color = colors.halo
        canvas.drawPath(sign((if (hazard.confirmed) 3.6f else 2.4f) * dp), fill)
        if (hazard.confirmed) {
            fill.color = HazardSigns.rim(colors)
            canvas.drawPath(sign(2 * dp), fill)
            fill.color = color
            canvas.drawPath(sign(0f), fill)
        } else {
            line.color = HazardSigns.readable(color, colors.halo)
            line.strokeWidth = 2 * dp
            line.pathEffect = DashPathEffect(floatArrayOf(4 * dp, 4 * dp), 0f)
            canvas.drawPath(sign(0f), line)
            line.pathEffect = null
        }
        // Neighbours don't move in step.
        val part = Math.floorMod(hazard.id.hashCode(), HazardScenes.LOOP_MILLIS.toInt())
        scene(canvas, hazard.kind, x, middle, r - (if (hazard.confirmed) 1f else 3.5f) * dp, part, faint = !hazard.confirmed)
        val box = RectF(x - r, middle - r, x + r, y)
        taken += box
        // Under your own dot the name would be lost: it goes below that.
        text(canvas, hazard.label, x, y + 18 * dp, 16 * dp, area, taken) ||
            text(canvas, hazard.label, x, y + 38 * dp, 16 * dp, area, taken)
        return box
    }

    /** The phone's little scene of [kind], in a circle of [radius] around [x], [y]. It moves only while you stand still. */
    private fun scene(canvas: Canvas, kind: String, x: Float, y: Float, radius: Float, part: Int = 0, faint: Boolean = false) {
        val millis = if (alive) SystemClock.uptimeMillis() + part else null
        scenes.draw(canvas, kind, x, y, radius, millis, night = colors === CarTheme.nightVision, faint)
    }

    private val scenes = HazardScenes(context)

    /** Whether the signs move, and there are some to be seen. */
    private var alive = false
    private var signsShown = false
    private val nextFrame = Runnable { redraw() }

    /** Positions come every second. Without news, nobody knows that you still stand. */
    private fun mayMove() = CarLink.now?.stopped == true &&
        SystemClock.uptimeMillis() - movedAt < NEWS_MILLIS &&
        (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || ValueAnimator.areAnimatorsEnabled())

    /** From where the whole trip can be seen, or null when there is none. */
    private fun whole(area: Rect, dp: Float): Pose? {
        val road = route ?: return null
        val all = Strand(road.points).run { RectF(west, north, east, south) }
        for (end in ends) all.union(end.x, end.y)
        val room = 40 * dp
        val fit = min(
            max(1f, area.width() - 2 * room) / max(300f, all.width()),
            max(1f, area.height() - 2 * room) / max(300f, all.height()),
        )
        return Pose(all.centerX(), all.centerY(), heading = 0f, along = 0f, scale = fit / max(1f, area.height() * 0.72f))
    }

    /** A stop has its number on it, the end of the trip a flag. */
    private fun pin(canvas: Canvas, number: String?, x: Float, y: Float, dp: Float, taken: MutableList<RectF>) {
        val r = 13 * dp
        val top = y - 34 * dp
        for ((color, more) in listOf(colors.routeCasing to 2.5f * dp, colors.route to 0f)) {
            line.color = color
            line.strokeWidth = 3 * dp + 2 * more
            canvas.drawLine(x, y, x, top, line)
            fill.color = color
            canvas.drawCircle(x, top, r + more, fill)
        }
        if (number != null) {
            label.textSize = 18 * dp
            label.color = colors.routeCasing
            canvas.drawText(number, x, top + 6.3f * dp, label)
        } else {
            fill.color = colors.routeCasing
            canvas.drawRect(x - 5 * dp, top - 7 * dp, x - 3.2f * dp, top + 7.5f * dp, fill)
            val flag = Path().apply {
                moveTo(x - 4 * dp, top - 7 * dp)
                lineTo(x + 7 * dp, top - 3 * dp)
                lineTo(x - 4 * dp, top + 1.5f * dp)
                close()
            }
            canvas.drawPath(flag, fill)
        }
        taken += RectF(x - r, top - r, x + r, y)
    }

    /** What another way takes, on a tag that stands on it. Null when there is no room for one. */
    private fun tag(canvas: Canvas, words: String, at: Spot, dp: Float, area: Rect, taken: MutableList<RectF>): RectF? {
        val unit = dp * at.upright()
        label.textSize = 20 * unit
        val half = label.measureText(words) / 2 + 12 * unit
        val box = RectF(at.x - half, at.y - 44 * unit, at.x + half, at.y - 10 * unit)
        if (box.left < area.left || box.right > area.right || box.top < area.top || at.y > area.bottom) return null
        if (taken.any { RectF.intersects(it, box) }) return null
        taken += box
        shape.rewind()
        shape.addRoundRect(box, 10 * unit, 10 * unit, Path.Direction.CW)
        val point = Path().apply {
            moveTo(at.x - 8 * unit, box.bottom - 1)
            lineTo(at.x + 8 * unit, box.bottom - 1)
            lineTo(at.x, at.y)
            close()
        }
        shape.op(point, Path.Op.UNION)
        line.color = colors.later
        line.strokeWidth = 5 * unit
        canvas.drawPath(shape, line)
        fill.color = colors.halo
        canvas.drawPath(shape, fill)
        write(canvas, words, at.x, box.bottom - 10 * unit, 20 * unit, colors.text)
        return box
    }

    /** False when it would run off the map or over another name. */
    private fun text(canvas: Canvas, words: String, x: Float, y: Float, size: Float, area: Rect, taken: MutableList<RectF>): Boolean {
        label.textSize = size
        val half = label.measureText(words) / 2 + size * 0.3f
        val box = RectF(x - half, y - size, x + half, y + size * 0.35f)
        if (box.left < area.left || box.right > area.right || box.top < area.top || box.bottom > area.bottom) return false
        if (taken.any { RectF.intersects(it, box) }) return false
        taken += box
        halo(canvas, words, x, y, size)
        return true
    }

    private fun halo(canvas: Canvas, words: String, x: Float, y: Float, size: Float) {
        label.textSize = size
        label.style = Paint.Style.STROKE
        label.strokeWidth = size * 0.28f
        label.color = colors.halo
        canvas.drawText(words, x, y, label)
        label.style = Paint.Style.FILL
        label.color = colors.text
        canvas.drawText(words, x, y, label)
    }

    /** A dot while looking; on the road an arrow, until the phone has said what you drive. */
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
        fill.color = colors.text
        canvas.drawPath(shape, fill)
    }

    private fun alpha(color: Int, alpha: Int) = Color.argb(alpha, Color.red(color), Color.green(color), Color.blue(color))

    private companion object {
        const val METERS_PER_DEGREE = 111_320.0

        /** As lib/pois/poi.dart measures: along a great circle, not the equator. */
        const val REAL_METERS_PER_DEGREE = 111_194.93

        /** The longest piece of a street that is drawn in one width. */
        const val PIECE = 300f

        /** Things drawn smaller than this, as a share of their size here, are left out. */
        const val TOO_FAR = 0.12f

        /** How large the nudge before traffic lights is, beside a warning. */
        const val NUDGE = 0.72f

        /** From this many dp on, a map has room for everything at its full size. */
        const val FULL_WIDTH = 440f
        const val FULL_HEIGHT = 330f

        /** The least that can be pressed while driving, in dp, as Google has it for cars. */
        const val TOUCH = 76f

        /** Smaller than this, a sign can't be read from the driver's seat. */
        const val SMALLEST = 0.55f

        /** How far down another way its tag may stand, best first. */
        val TAG_METERS = listOf(180f, 120f, 260f, 360f, 70f, 500f, 700f, 1000f)

        /** How far down the road its signs show, and how many. */
        const val SIGNS_AHEAD = 1200f
        const val MAX_SIGNS = 5

        const val CHEER_MILLIS = 1500f
        val LAMPS = intArrayOf(0xFFFF4B3E.toInt(), 0xFFFFC02E.toInt(), 0xFF3DDC74.toInt())

        /** Widths of a line to size 1; the last band is for what is nearer than you. */
        const val BANDS = 4f

        /** Where your road changes width, in eye's distances from you. */
        val CUTS = floatArrayOf(Tilt.FAR, 7f, 3.5f, 1.8f, 1f, 0.55f, 0.25f, 0f)

        /** Turns that need no sign: the first has been made, the last has a flag. */
        val NO_SIGN = setOf("start", "straight", "arrive")
        val COMPASS = listOf("N", "NE", "E", "SE", "S", "SW", "W", "NW")

        /** Pixels to one of a vehicle's own, before the screen's density. */
        const val VEHICLE = 1.9f
        const val FRAME_MILLIS = 40L
        const val NEWS_MILLIS = 6000L
        const val MAX_NAMES = 7

        /** Half the size of your arrow, which no name may lie under. */
        const val YOU = 15

        /** Further than this the flat-earth sums start to show. */
        const val MAX_FROM_ORIGIN = 150_000f
    }
}
