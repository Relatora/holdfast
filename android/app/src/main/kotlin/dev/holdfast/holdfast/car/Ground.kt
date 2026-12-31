package dev.holdfast.holdfast.car

import android.graphics.Path
import android.graphics.Rect
import kotlin.math.abs
import kotlin.math.atan
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * A line or a shore: metres east and south, in pairs, with the circle round
 * it, so that what can't be seen is passed over without looking at a point.
 */
internal class Strand(val points: FloatArray) {
    val west: Float
    val north: Float
    val east: Float
    val south: Float

    init {
        var w = Float.MAX_VALUE
        var e = -Float.MAX_VALUE
        var n = Float.MAX_VALUE
        var s = -Float.MAX_VALUE
        for (i in points.indices step 2) {
            w = min(w, points[i])
            e = max(e, points[i])
            n = min(n, points[i + 1])
            s = max(s, points[i + 1])
        }
        west = w
        east = e
        north = n
        south = s
    }

    val x = (west + east) / 2
    val y = (north + south) / 2
    val radius = hypot(east - west, south - north) / 2

    /**
     * In pieces no longer than [most] metres. A line is drawn in one width,
     * and a long road ahead of you needs many: wide here, thin far away.
     */
    fun chopped(most: Float): List<Strand> {
        val pieces = mutableListOf<Strand>()
        var piece = mutableListOf(points[0], points[1])
        var length = 0f
        for (i in 2 until points.size step 2) {
            var fromX = points[i - 2]
            var fromY = points[i - 1]
            var left = hypot(points[i] - fromX, points[i + 1] - fromY)
            while (length + left > most) {
                val t = (most - length) / left
                fromX += (points[i] - fromX) * t
                fromY += (points[i + 1] - fromY) * t
                left -= most - length
                piece += listOf(fromX, fromY)
                pieces += Strand(piece.toFloatArray())
                piece = mutableListOf(fromX, fromY)
                length = 0f
            }
            length += left
            piece += listOf(points[i], points[i + 1])
        }
        pieces += Strand(piece.toFloatArray())
        return pieces
    }
}

/**
 * Where a place on the ground is on the screen. [x] and [y] are what the
 * view is about, in metres east and south; [scale] is pixels to a metre there.
 *
 * Every point is worked out here rather than by a tilted canvas: older
 * phones draw lines that pass behind the eye of such a canvas across the
 * whole screen. Here they are cut off at [near] first.
 */
internal abstract class Ground(
    private val x: Float,
    private val y: Float,
    heading: Float,
    val middle: Float,
    val scale: Float,
) {
    private val sine = sin(Math.toRadians(heading.toDouble())).toFloat()
    private val cosine = cos(Math.toRadians(heading.toDouble())).toFloat()

    /** Metres to the right, and ahead. */
    fun right(px: Float, py: Float) = (px - x) * cosine + (py - y) * sine
    fun ahead(px: Float, py: Float) = (px - x) * sine - (py - y) * cosine

    /** Nothing nearer than this, in metres ahead, is on the screen. */
    abstract val near: Float

    /** Pixels to a metre, [ahead] metres on. */
    abstract fun size(ahead: Float): Float
    abstract fun screenY(ahead: Float): Float
    fun screenX(right: Float, ahead: Float) = middle + right * size(ahead)

    /** Whether any of a circle is on the screen. */
    abstract fun sees(right: Float, ahead: Float, radius: Float): Boolean
    fun sees(strand: Strand) = sees(right(strand.x, strand.y), ahead(strand.x, strand.y), strand.radius)

    /** Adds the line through [p] to [into], without what lies behind the eye. */
    fun line(p: FloatArray, into: Path) {
        var r0 = right(p[0], p[1])
        var a0 = ahead(p[0], p[1])
        var down = false
        for (i in 2 until p.size step 2) {
            val r1 = right(p[i], p[i + 1])
            val a1 = ahead(p[i], p[i + 1])
            if (a0 > near || a1 > near) {
                if (a0 <= near) {
                    into.moveTo(screenX(cut(r0, a0, r1, a1), near), screenY(near))
                    down = true
                } else if (!down) {
                    into.moveTo(screenX(r0, a0), screenY(a0))
                    down = true
                }
                if (a1 <= near) {
                    into.lineTo(screenX(cut(r0, a0, r1, a1), near), screenY(near))
                    down = false
                } else {
                    into.lineTo(screenX(r1, a1), screenY(a1))
                }
            }
            r0 = r1
            a0 = a1
        }
    }

    /**
     * Adds the line through [p] to [into] as an area to fill: [width] pixels
     * wide where you are, and narrower the further away. On the screen both the
     * height of a point and the size of things there change evenly, so a piece
     * with two straight sides is exactly right, however long it is.
     *
     * It is one outline, up the left side and down the right: pieces laid over
     * each other leave specks where their edges meet.
     */
    fun ribbon(p: FloatArray, width: Float, into: Path) {
        left.clear()
        right.clear()
        var r0 = right(p[0], p[1])
        var a0 = ahead(p[0], p[1])
        // The way the last piece went. None yet: it starts here.
        var lastX = 0f
        var lastY = 0f
        fun close(x: Float, y: Float, half: Float) {
            into.addCircle(x, y, half, Path.Direction.CCW)
            into.moveTo(left.x(0), left.y(0))
            for (i in 1 until left.size) into.lineTo(left.x(i), left.y(i))
            for (i in right.size - 1 downTo 0) into.lineTo(right.x(i), right.y(i))
            into.close()
            left.clear()
            right.clear()
        }
        for (i in 2 until p.size step 2) {
            val r1 = right(p[i], p[i + 1])
            val a1 = ahead(p[i], p[i + 1])
            if (a0 > near || a1 > near) {
                val fromA = max(a0, near)
                val toA = max(a1, near)
                val x0 = screenX(if (a0 < near) cut(r0, a0, r1, a1) else r0, fromA)
                val x1 = screenX(if (a1 < near) cut(r0, a0, r1, a1) else r1, toA)
                val y0 = screenY(fromA)
                val y1 = screenY(toA)
                val half0 = max(0.5f, width * size(fromA) / scale / 2)
                val half1 = max(0.5f, width * size(toA) / scale / 2)
                val length = hypot(x1 - x0, y1 - y0)
                if (length > 0.01f) {
                    val dx = (x1 - x0) / length
                    val dy = (y1 - y0) / length
                    if (left.size == 0) {
                        into.addCircle(x0, y0, half0, Path.Direction.CCW)
                    } else {
                        // Round the outside of a sharp bend, and on the inside go
                        // by the middle: straight across would turn it inside out.
                        if (lastX * dx + lastY * dy < 0.8f) into.addCircle(x0, y0, half0, Path.Direction.CCW)
                        (if (lastX * dy - lastY * dx > 0) left else right).add(x0, y0)
                    }
                    left.add(x0 - dy * half0, y0 + dx * half0)
                    left.add(x1 - dy * half1, y1 + dx * half1)
                    right.add(x0 + dy * half0, y0 - dx * half0)
                    right.add(x1 + dy * half1, y1 - dx * half1)
                    lastX = dx
                    lastY = dy
                }
                if (left.size > 0 && (a1 <= near || i == p.size - 2)) close(x1, y1, half1)
            }
            r0 = r1
            a0 = a1
        }
    }

    /** The two sides of a ribbon, used again: every frame has many. */
    private val left = Side()
    private val right = Side()

    /** Points in one array that only ever grows: a list would make an object of every number. */
    private class Side {
        private var points = FloatArray(128)
        var size = 0
            private set

        fun x(i: Int) = points[i * 2]
        fun y(i: Int) = points[i * 2 + 1]

        fun add(x: Float, y: Float) {
            if (size * 2 == points.size) points = points.copyOf(points.size * 2)
            points[size * 2] = x
            points[size * 2 + 1] = y
            size++
        }

        fun clear() {
            size = 0
        }
    }

    /** Adds the area inside [p] to [into], cut off the same way. */
    fun ring(p: FloatArray, into: Path) {
        if (p.size < 6) return
        var r0 = right(p[p.size - 2], p[p.size - 1])
        var a0 = ahead(p[p.size - 2], p[p.size - 1])
        var first = true
        fun to(right: Float, ahead: Float) {
            val sx = screenX(right, ahead)
            val sy = screenY(ahead)
            if (first) into.moveTo(sx, sy) else into.lineTo(sx, sy)
            first = false
        }
        for (i in p.indices step 2) {
            val r1 = right(p[i], p[i + 1])
            val a1 = ahead(p[i], p[i + 1])
            if ((a0 > near) != (a1 > near)) to(cut(r0, a0, r1, a1), near)
            if (a1 > near) to(r1, a1)
            r0 = r1
            a0 = a1
        }
        if (!first) into.close()
    }

    /** How far to the right a line crosses [near]. */
    private fun cut(r0: Float, a0: Float, r1: Float, a1: Float) = r0 + (r1 - r0) * (near - a0) / (a1 - a0)
}

/** The ground from straight above, its middle in the middle of [area]. */
internal class Flat(area: Rect, private val width: Int, private val height: Int, x: Float, y: Float, scale: Float) :
    Ground(x, y, 0f, area.exactCenterX(), scale) {

    private val middleY = area.exactCenterY()

    override val near = Float.NEGATIVE_INFINITY
    override fun size(ahead: Float) = scale
    override fun screenY(ahead: Float) = middleY - ahead * scale

    override fun sees(right: Float, ahead: Float, radius: Float): Boolean {
        val r = radius * scale
        val sx = screenX(right, ahead)
        val sy = screenY(ahead)
        return sx + r > 0 && sx - r < width && sy + r > 0 && sy - r < height
    }
}

/** The ground from above and behind you, leaning away to a horizon. */
internal class Tilt(area: Rect, width: Int, height: Int, x: Float, y: Float, heading: Float, scale: Float) :
    Ground(x, y, heading, area.exactCenterX(), scale) {
    /** How far the eye is from the picture, which sets how much of the sides it sees. */
    val eye = area.height() * 1.04f
    val horizon = area.top + area.height() * 0.25f
    private val youY = area.top + area.height() * YOU_AT

    /** How far the eye is behind you, and how high, in metres. */
    val behind = eye / scale
    private val high = (youY - horizon) / scale

    /** How steeply the eye looks down on you, in radians. */
    val slope = atan(high / behind)

    // Just under the bottom of the screen.
    override val near = -behind * min(0.8f, 1 - (youY - horizon) / (height * 1.1f - horizon))
    private val wide = max(area.exactCenterX(), width - area.exactCenterX()) / eye

    override fun size(ahead: Float) = eye / (ahead + behind)
    override fun screenY(ahead: Float) = horizon + high * size(ahead)

    override fun sees(right: Float, ahead: Float, radius: Float) =
        ahead + radius > near && ahead - radius < behind * FAR &&
            abs(right) - radius < (max(ahead + radius, near) + behind) * wide

    companion object {
        /** How far down the screen you are. */
        const val YOU_AT = 0.77f

        /** Beyond this many times the eye's distance, everything is haze. */
        const val FAR = 14f
    }
}

/**
 * The road of the trip, to be cut anywhere along it. [along] is how far each
 * point is from the start, measured as the phone measures it.
 */
internal class RoadLine(val points: FloatArray, private val along: FloatArray) {
    val length = along.last()

    private fun before(at: Float): Int {
        val i = along.binarySearch(at)
        return (if (i >= 0) i else -i - 2).coerceIn(0, max(0, along.size - 2))
    }

    fun x(at: Float) = between(at, 0)
    fun y(at: Float) = between(at, 1)

    private fun between(at: Float, axis: Int): Float {
        val i = before(at)
        val span = along[i + 1] - along[i]
        val t = if (span <= 0) 0f else ((at - along[i]) / span).coerceIn(0f, 1f)
        return points[i * 2 + axis] + (points[i * 2 + 2 + axis] - points[i * 2 + axis]) * t
    }

    /** From [from] to [to] metres along it, as points. */
    fun part(from: Float, to: Float): FloatArray {
        var first = before(from) + 1
        while (first < along.size && along[first] <= from) first++
        var last = before(to)
        while (last >= 0 && along[last] >= to) last--
        val between = max(0, last - first + 1)
        val part = FloatArray((between + 2) * 2)
        part[0] = x(from)
        part[1] = y(from)
        if (between > 0) points.copyInto(part, 2, first * 2, (last + 1) * 2)
        part[part.size - 2] = x(to)
        part[part.size - 1] = y(to)
        return part
    }

    /**
     * The same road with its corners rounded, as they are driven. Each keeps
     * its place [along] the road, so whatever lies on the road stays there.
     */
    fun rounded(): RoadLine {
        if (along.size < 3) return this
        val points = mutableListOf(this.points[0], this.points[1])
        val along = mutableListOf(this.along[0])
        for (i in 1 until this.along.size - 1) {
            val here = this.along[i]
            // Less than half of either side: the next corner needs the rest.
            val cut = min(CORNER, 0.45f * min(here - this.along[i - 1], this.along[i + 1] - here))
            val x = this.points[i * 2]
            val y = this.points[i * 2 + 1]
            if (cut < 0.5f || straight(i)) {
                points += listOf(x, y)
                along += here
                continue
            }
            val fromX = x(here - cut)
            val fromY = y(here - cut)
            val toX = x(here + cut)
            val toY = y(here + cut)
            for (step in 0..STEPS) {
                val t = step / STEPS.toFloat()
                val s = 1 - t
                points += listOf(s * s * fromX + 2 * s * t * x + t * t * toX, s * s * fromY + 2 * s * t * y + t * t * toY)
                along += here - cut + 2 * cut * t
            }
        }
        points += listOf(this.points[this.points.size - 2], this.points.last())
        along += this.along.last()
        return RoadLine(points.toFloatArray(), along.toFloatArray())
    }

    /** Whether the road hardly bends at its point [i]. */
    private fun straight(i: Int): Boolean {
        val inX = points[i * 2] - points[i * 2 - 2]
        val inY = points[i * 2 + 1] - points[i * 2 - 1]
        val outX = points[i * 2 + 2] - points[i * 2]
        val outY = points[i * 2 + 3] - points[i * 2 + 1]
        return abs(inX * outY - inY * outX) < 0.05f * hypot(inX, inY) * hypot(outX, outY) && inX * outX + inY * outY > 0
    }

    private companion object {
        /** How far before a corner the road starts to turn, in metres, and in how many pieces. */
        const val CORNER = 20f
        const val STEPS = 8
    }
}
