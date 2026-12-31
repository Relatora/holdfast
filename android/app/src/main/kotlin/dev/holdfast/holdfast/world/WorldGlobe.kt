package dev.holdfast.holdfast.world

import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.RadialGradient
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import androidx.core.graphics.ColorUtils
import java.time.Instant
import java.time.ZoneOffset
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

/** The app's globe, turned to one event, as a picture for the home screen. */
class WorldGlobe(private val world: WorldOutline, private val icon: (kind: String) -> Bitmap?) {

    /**
     * [size] pixels across. [on] is what the globe is turned to and shows
     * large; the other [events] are small lights, wherever they are in sight.
     */
    fun draw(size: Int, look: WorldLook, time: Instant, events: List<WorldEvent>, on: WorldEvent?): Bitmap {
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        // Room around it for the air. Solar storms are seen from over the
        // north, where their lights are.
        val view = when {
            on == null -> View(size, 0.0, 15.0)
            on.kind == "solar" -> View(size, -95.0, 52.0)
            else -> View(size, on.lon, on.lat.coerceIn(-60.0, 60.0))
        }
        drawWorld(canvas, view, look)
        drawNight(canvas, view, look, time)
        val unit = size / 100f
        // The weakest first, so that the strongest end up on top.
        for (event in events.asReversed()) {
            if (event.kind == "solar") {
                drawLights(canvas, view, look, event)
            } else if (event.id != on?.id) {
                drawLight(canvas, view, look, event, unit)
            }
        }
        if (on != null && on.kind != "solar") drawChosen(canvas, view, look, on, unit)
        return bitmap
    }

    /** Which half of the world is in sight, and where on the picture. */
    private class View(size: Int, val lon: Double, val lat: Double) {
        val middle = size / 2f
        val radius = size * 0.43f
        private val a = lon * RAD
        private val b = lat * RAD
        private val ex = -sin(a)
        private val ey = cos(a)
        private val nx = -sin(b) * cos(a)
        private val ny = -sin(b) * sin(a)
        private val nz = cos(b)
        val ux = cos(b) * cos(a)
        val uy = cos(b) * sin(a)
        val uz = sin(b)

        // Seen from the globe's middle, -1 to 1.
        fun right(x: Double, y: Double) = x * ex + y * ey
        fun down(x: Double, y: Double, z: Double) = -(x * nx + y * ny + z * nz)
        fun towards(x: Double, y: Double, z: Double) = x * ux + y * uy + z * uz

        /** Where on the picture, and how far it is turned towards you. */
        fun spot(lon: Double, lat: Double): Triple<Float, Float, Double> {
            val x = cos(lat * RAD) * cos(lon * RAD)
            val y = cos(lat * RAD) * sin(lon * RAD)
            val z = sin(lat * RAD)
            return Triple(
                middle + (right(x, y) * radius).toFloat(),
                middle + (down(x, y, z) * radius).toFloat(),
                towards(x, y, z),
            )
        }

        /** The place under a point of the globe, as a point on a ball. */
        fun place(right: Double, up: Double, towards: Double) = Triple(
            right * ex + up * nx + towards * ux,
            right * ey + up * ny + towards * uy,
            up * nz + towards * uz,
        )
    }

    // ---- The world ----------------------------------------------------------

    private fun drawWorld(canvas: Canvas, v: View, look: WorldLook) {
        val m = v.middle
        val r = v.radius
        val fill = Paint(Paint.ANTI_ALIAS_FLAG)
        fill.shader = RadialGradient(
            m, m, r * 1.16f,
            intArrayOf(
                ColorUtils.setAlphaComponent(look.air, 0),
                ColorUtils.setAlphaComponent(look.air, 110),
                ColorUtils.setAlphaComponent(look.air, 0),
            ),
            floatArrayOf(0.7f, 0.97f / 1.16f, 1f), Shader.TileMode.CLAMP,
        )
        canvas.drawCircle(m, m, r * 1.16f, fill)
        fill.shader = RadialGradient(m - r * 0.35f, m - r * 0.4f, r * 1.6f, look.sea, look.deep, Shader.TileMode.CLAMP)
        canvas.drawCircle(m, m, r, fill)

        canvas.save()
        canvas.clipPath(Path().apply { addCircle(m, m, r, Path.Direction.CW) })
        fill.shader = null
        fill.color = look.land
        canvas.drawPath(land(v), fill)
        val line = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeJoin = Paint.Join.ROUND
            strokeWidth = r / 170
        }
        canvas.drawPath(lines(world.borders, v, closed = false), line.apply { color = look.border })
        canvas.drawPath(lines(world.shores, v, closed = true), line.apply { color = look.coast })
        canvas.restore()
    }

    /**
     * All the land in sight, as lib/centre/globe/globe_paths.dart has it: a
     * point at the back is moved straight outwards to the edge. That comes
     * out right, except when the land includes the very back of the globe.
     * Then it is inside out, and adding the whole disc turns it back.
     */
    private fun land(v: View): Path {
        val path = Path().apply { fillType = Path.FillType.EVEN_ODD }
        val r = v.radius.toDouble()
        val edge = r * 1.01
        val backLon = lonFrom(v.lon + 180, 0.0)
        val backLat = -v.lat
        var roundMiddle = false
        var landInMiddle = false
        var landAtBack = false

        for (line in world.shores) {
            if (line.contains(v.lon, v.lat)) landInMiddle = !landInMiddle
            if ((0 until line.size).none { v.towards(line.x[it], line.y[it], line.z[it]) > 0 }) continue
            if (line.contains(backLon, backLat)) landAtBack = !landAtBack

            var lastX = 0.0
            var lastY = 0.0
            var lastHidden = false
            fun lineTo(x: Double, y: Double) {
                if ((lastY > 0) != (y > 0) && lastX + (x - lastX) * lastY / (lastY - y) > 0) roundMiddle = !roundMiddle
                path.lineTo(v.middle + x.toFloat(), v.middle + y.toFloat())
                lastX = x
                lastY = y
            }
            for (step in 0..line.size) {
                val i = step % line.size
                var x = v.right(line.x[i], line.y[i])
                var y = v.down(line.x[i], line.y[i], line.z[i])
                val hidden = v.towards(line.x[i], line.y[i], line.z[i]) <= 0
                if (hidden) {
                    // At the very back every way is outwards; any one will do.
                    val far = sqrt(x * x + y * y)
                    x = if (far < 1e-9) edge else x / far * edge
                    y = if (far < 1e-9) 0.0 else y / far * edge
                } else {
                    x *= r
                    y *= r
                }
                if (step == 0) {
                    path.moveTo(v.middle + x.toFloat(), v.middle + y.toFloat())
                    lastX = x
                    lastY = y
                } else {
                    if (hidden && lastHidden) {
                        // Along the edge, in steps that stay outside the globe.
                        val from = atan2(lastY, lastX)
                        val turn = atan2(lastX * y - lastY * x, lastX * x + lastY * y)
                        val steps = ceil(abs(turn) / 0.2).toInt()
                        for (s in 1 until steps) {
                            lineTo(edge * cos(from + turn * s / steps), edge * sin(from + turn * s / steps))
                        }
                    }
                    lineTo(x, y)
                }
                lastHidden = hidden
            }
            path.close()
        }

        // Two ways to tell. They only disagree when a coast runs through the
        // middle or the very back; the one that is not on a coast is right.
        var inside = landAtBack
        if (inside != (roundMiddle != landInMiddle)) {
            fun nearest(lon: Double, lat: Double) = world.shores.minOf { it.distanceTo(lon, lat) }
            if (nearest(backLon, backLat) < nearest(v.lon, v.lat)) inside = !inside
        }
        if (inside) path.addCircle(v.middle, v.middle, edge.toFloat(), Path.Direction.CW)
        return path
    }

    private fun lines(lines: List<OutlineLine>, v: View, closed: Boolean) = Path().apply {
        for (line in lines) {
            var pen = false
            for (i in 0 until if (closed) line.size + 1 else line.size) {
                val k = i % line.size
                if (v.towards(line.x[k], line.y[k], line.z[k]) <= 0) {
                    pen = false
                    continue
                }
                val x = v.middle + (v.right(line.x[k], line.y[k]) * v.radius).toFloat()
                val y = v.middle + (v.down(line.x[k], line.y[k], line.z[k]) * v.radius).toFloat()
                if (pen && !(closed && line.isCut(i - 1))) lineTo(x, y) else moveTo(x, y)
                pen = true
            }
        }
    }

    /** The side where the sun is down, soft enough to be drawn small and stretched. */
    private fun drawNight(canvas: Canvas, v: View, look: WorldLook, time: Instant) {
        val (sunLon, sunLat) = sunAbove(time)
        val sx = cos(sunLat * RAD) * cos(sunLon * RAD)
        val sy = cos(sunLat * RAD) * sin(sunLon * RAD)
        val sz = sin(sunLat * RAD)
        val n = 72
        val pixels = IntArray(n * n) { i ->
            val right = (i % n + 0.5) / n * 2 - 1
            val up = 1 - (i / n + 0.5) / n * 2
            // Past the edge it goes on as at the edge, or the stretching
            // would leave a bright seam there.
            val far = max(1.0, sqrt(right * right + up * up))
            val a = right / far
            val b = up / far
            val (x, y, z) = v.place(a, b, sqrt(max(0.0, 1 - a * a - b * b)))
            val dark = ((0.02 - (x * sx + y * sy + z * sz)) / 0.228).coerceIn(0.0, 1.0)
            ColorUtils.setAlphaComponent(look.dark, (look.darkness * dark * dark * (3 - 2 * dark) * 255).toInt())
        }
        val small = Bitmap.createBitmap(pixels, n, n, Bitmap.Config.ARGB_8888)
        canvas.save()
        canvas.clipPath(Path().apply { addCircle(v.middle, v.middle, v.radius, Path.Direction.CW) })
        val whole = RectF(v.middle - v.radius, v.middle - v.radius, v.middle + v.radius, v.middle + v.radius)
        canvas.drawBitmap(small, null, whole, Paint(Paint.FILTER_BITMAP_FLAG))
        canvas.restore()
        small.recycle()
    }

    // ---- Events ---------------------------------------------------------------

    private fun drawLight(canvas: Canvas, v: View, look: WorldLook, event: WorldEvent, unit: Float) {
        val (x, y, front) = v.spot(event.lon, event.lat)
        if (front <= 0.05) return
        val color = look.colorOf(event.kind)
        val seen = ((front - 0.05) / 0.2).coerceIn(0.0, 1.0)
        val size = if (event.isMinor) 0.8f * unit else (1.1f + event.level * 0.35f) * unit
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        if (!event.isMinor) {
            paint.color = ColorUtils.setAlphaComponent(color, (70 * seen).toInt())
            canvas.drawCircle(x, y, size * 2.1f, paint)
        }
        paint.color = ColorUtils.setAlphaComponent(color, ((if (event.isMinor) 150 else 255) * seen).toInt())
        canvas.drawCircle(x, y, size, paint)
    }

    private fun drawChosen(canvas: Canvas, v: View, look: WorldLook, event: WorldEvent, unit: Float) {
        val (x, y, _) = v.spot(event.lon, event.lat)
        val color = look.colorOf(event.kind)
        val r = 8.5f * unit
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        for ((far, strength) in listOf(2.3f to 34, 1.6f to 62)) {
            paint.color = ColorUtils.setAlphaComponent(color, strength)
            canvas.drawCircle(x, y, r * far, paint)
        }
        paint.color = look.halo
        canvas.drawCircle(x, y, r + unit, paint)
        paint.color = color
        canvas.drawCircle(x, y, r, paint)
        val picture = icon(event.kind) ?: return
        paint.colorFilter = PorterDuffColorFilter(look.halo, PorterDuff.Mode.SRC_IN)
        paint.isFilterBitmap = true
        val half = r * 0.68f
        canvas.drawBitmap(picture, Rect(0, 0, picture.width, picture.height), RectF(x - half, y - half, x + half, y + half), paint)
    }

    /** A solar storm: lights in a ring around each magnetic pole, as far out as it reaches. */
    private fun drawLights(canvas: Canvas, v: View, look: WorldLook, event: WorldEvent) {
        val reaches = 65.0 - event.solarLevel.coerceAtLeast(1) * 5 + 2
        val color = look.colorOf("solar")
        val glow = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
        }
        for (side in listOf(1, -1)) {
            val ring = Path()
            var pen = false
            for (i in 0..120) {
                val (lon, lat) = atGeomagnetic(side * reaches, i * 3.0)
                val (x, y, front) = v.spot(lon, lat)
                if (front <= 0) {
                    pen = false
                    continue
                }
                if (pen) ring.lineTo(x, y) else ring.moveTo(x, y)
                pen = true
            }
            for ((width, strength) in listOf(0.13f to 90, 0.05f to 170, 0.014f to 255)) {
                glow.strokeWidth = v.radius * width
                glow.color = ColorUtils.setAlphaComponent(color, strength)
                glow.maskFilter = if (width > 0.02f) BlurMaskFilter(v.radius * width * 0.6f, BlurMaskFilter.Blur.NORMAL) else null
                canvas.drawPath(ring, glow)
            }
        }
    }

    internal companion object {
        /** The place the sun is straight above, longitude and latitude, to within a degree. */
        fun sunAbove(time: Instant): Pair<Double, Double> {
            val u = time.atOffset(ZoneOffset.UTC)
            val minutes = u.hour * 60 + u.minute
            val day = u.dayOfYear - 1 + minutes / 1440.0
            val lat = -23.44 * cos(2 * PI / 365 * (day + 10))
            // The sun runs up to a quarter of an hour ahead of the clock, or behind.
            val b = 2 * PI / 365 * (day - 81)
            val early = 9.87 * sin(2 * b) - 7.53 * cos(b) - 1.5 * sin(b)
            return lonFrom(180 - (minutes + early) / 4, 0.0) to lat
        }

        /** [round] degrees along the circle of [latitude] about the magnetic pole. */
        private fun atGeomagnetic(latitude: Double, round: Double): Pair<Double, Double> {
            val a = 80.8 * RAD
            val far = (90 - latitude) * RAD
            val b = round * RAD
            val sine = sin(a) * cos(far) + cos(a) * sin(far) * cos(b)
            val east = atan2(sin(b) * sin(far) * cos(a), cos(far) - sin(a) * sine)
            return lonFrom(-72.8 + east / RAD, 0.0) to asin(sine.coerceIn(-1.0, 1.0)) / RAD
        }
    }
}

/** The colours of the app's globe (lib/centre/globe/globe_look.dart), and of the words beside it. */
enum class WorldLook(
    val card: Int, val sea: Int, val deep: Int, val land: Int, val coast: Int, val border: Int,
    val dark: Int, val darkness: Double, val air: Int, val ink: Int, val quiet: Int, val halo: Int,
) {
    DUSK(
        card = c(0xFF0A1A1E), sea = c(0xFF16424A), deep = c(0xFF0C262C), land = c(0xFF3F7A6C), coast = c(0xFF7FB9A3),
        border = c(0x8C0C262C), dark = c(0xFF030E14), darkness = 0.62, air = c(0xFF78D2BE), ink = c(0xFFEAF1EA),
        quiet = c(0xFFA9BDB6), halo = c(0xFF0A1A1E),
    ),
    DAY(
        card = c(0xFFDCEBE7), sea = c(0xFFD9EBE6), deep = c(0xFFA3CCC8), land = c(0xFFFBFDF5), coast = c(0xFF6B9B90),
        border = c(0x6B48646A), dark = c(0xFF103A48), darkness = 0.42, air = c(0xFFFFFFFF), ink = c(0xFF10262B),
        quiet = c(0xFF3D555A), halo = c(0xFFFBFDF8),
    ),

    /** Reds only, and few of them: night eyes take half an hour to come back. */
    NIGHT(
        card = c(0xFF000000), sea = c(0xFF0D0200), deep = c(0xFF050000), land = c(0xFF350A01), coast = c(0xFF8A1C04),
        border = c(0xB3000000), dark = c(0xFF000000), darkness = 0.6, air = c(0xFFA01E05), ink = c(0xFFFF4A24),
        quiet = c(0xFFC7371A), halo = c(0xFF000000),
    );

    fun colorOf(kind: String): Int = when (this) {
        DUSK -> COLORS[kind]?.first ?: ink
        DAY -> COLORS[kind]?.second ?: ink
        NIGHT -> c(0xFFFF4A1C)
    }

    companion object {
        /** Each kind's colour on the dark globe and on the light one, as in WorldKind. */
        internal val COLORS = mapOf(
            "quake" to (c(0xFFFFB627) to c(0xFFA86400)),
            "eruption" to (c(0xFFFF6F52) to c(0xFFC3371A)),
            "tsunami" to (c(0xFF35D9E0) to c(0xFF006F78)),
            "nuclear" to (c(0xFFFFE93D) to c(0xFF6E6200)),
            "storm" to (c(0xFF9FDCFF) to c(0xFF0F6A99)),
            "flood" to (c(0xFF5AB4FF) to c(0xFF1160B0)),
            "fire" to (c(0xFFFF9548) to c(0xFFB54A00)),
            "drought" to (c(0xFFE2C98F) to c(0xFF7A5D1D)),
            "outage" to (c(0xFFC3B5FF) to c(0xFF5A3FC0)),
            "weather" to (c(0xFFE9EEF6) to c(0xFF46566A)),
            "iceberg" to (c(0xFFB4F1FF) to c(0xFF14708A)),
            "solar" to (c(0xFFD4F55B) to c(0xFF557000)),
        )
    }
}

private fun c(argb: Long) = argb.toInt()
