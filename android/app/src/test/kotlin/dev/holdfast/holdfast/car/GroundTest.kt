package dev.holdfast.holdfast.car

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.time.Instant
import kotlin.math.abs
import kotlin.math.hypot

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = android.app.Application::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class GroundTest {
    private val area = Rect(430, 90, 1180, 720)

    /** At (100, 50), heading [heading], half a pixel to a metre. */
    private fun tilt(heading: Float = 0f) = Tilt(area, 1280, 720, 100f, 50f, heading, 0.5f)

    @Test
    fun `what is ahead is higher up, smaller and under the horizon`() {
        val ground = tilt()
        assertEquals(area.exactCenterX(), ground.screenX(0f, 0f), 0.01f)
        assertEquals(area.top + area.height() * Tilt.YOU_AT, ground.screenY(0f), 0.01f)
        assertEquals(0.5f, ground.size(0f), 0.001f)
        var last = ground.screenY(0f)
        for (ahead in listOf(100f, 1000f, 10_000f, 1_000_000f)) {
            val y = ground.screenY(ahead)
            assertTrue(y < last && y > ground.horizon)
            assertTrue(ground.size(ahead) < 0.5f)
            last = y
        }
    }

    @Test
    fun `heading east, what is east is ahead and what is south is to the right`() {
        val ground = tilt(heading = 90f)
        assertEquals(200f, ground.ahead(300f, 50f), 0.01f)
        assertEquals(200f, ground.right(100f, 250f), 0.01f)
    }

    @Test
    fun `nothing behind the eye is drawn across the screen`() {
        val ground = tilt()
        // From well behind you to far ahead, and a lake all round you.
        val line = Path().also { ground.line(floatArrayOf(90f, 9000f, 120f, -9000f, 500f, 9000f), it) }
        val lake = Path().also { ground.ring(floatArrayOf(-900f, 9000f, 900f, 9000f, 900f, -900f, -900f, -900f), it) }
        for (path in listOf(line, lake)) {
            val bounds = RectF().also { path.computeBounds(it, true) }
            assertTrue("$bounds", bounds.top >= ground.horizon && bounds.bottom < 2 * area.bottom && abs(bounds.left) < 5000)
        }
        // The near edge of the cut is under the bottom of the screen.
        assertTrue(ground.screenY(ground.near) > 720)
    }

    @Test
    fun `a road is a ribbon that narrows evenly, with no step or hole`() {
        val ground = tilt()
        val width = 40f
        val bitmap = Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888)
        // Straight ahead from behind you, then off to the right and back.
        val road = floatArrayOf(100f, 9000f, 100f, -900f, 400f, -1400f, 100f, -2500f)
        Canvas(bitmap).drawPath(Path().also { ground.ribbon(road, width, it) }, Paint())
        fun wide(y: Int) = (0 until 1280).count { Color.alpha(bitmap.getPixel(it, y)) > 127 }
        assertEquals(width, wide(ground.screenY(0f).toInt()).toFloat(), 2f)
        val bend = ground.screenY(950f).toInt() + 20
        var last = wide(719)
        for (y in 718 downTo bend) {
            val now = wide(y)
            assertTrue("at $y: $last then $now", now in last - 2..last) // Both sides at once.
            last = now
        }
        for (i in 3 until road.size - 2 step 2) {
            val x = ground.screenX(ground.right(road[i - 1], road[i]), ground.ahead(road[i - 1], road[i]))
            val y = ground.screenY(ground.ahead(road[i - 1], road[i]))
            assertTrue("a hole in the bend", Color.alpha(bitmap.getPixel(x.toInt(), y.toInt())) > 127)
        }
    }

    @Test
    fun `a rounded corner cuts it a little, and everything keeps its place along the road`() {
        val road = RoadLine(floatArrayOf(0f, 0f, 100f, 0f, 100f, 100f, 100f, 103f, 0f, 103f), floatArrayOf(0f, 100f, 200f, 203f, 303f))
        val round = road.rounded()
        assertEquals(road.length, round.length, 0f)
        for (at in 0..303) {
            val off = hypot(road.x(at.toFloat()) - round.x(at.toFloat()), road.y(at.toFloat()) - round.y(at.toFloat()))
            assertTrue("$at m along: $off m off", off < 8)
        }
        assertEquals("far from a corner nothing moves", 50f, round.x(50f), 0.001f)
        assertTrue("the corner is cut", round.x(100f) < 97f)
    }

    @Test
    fun `passes over only what can't be seen`() {
        val ground = tilt()
        for (x in -6000..6000 step 200) for (y in -9000..3000 step 200) {
            val r = ground.right(x.toFloat(), y.toFloat())
            val a = ground.ahead(x.toFloat(), y.toFloat())
            if (a <= ground.near) continue
            val onScreen = ground.screenX(r, a) in 0f..1280f && ground.screenY(a) in 0f..720f
            if (onScreen) assertTrue("$x, $y", ground.sees(r, a, 10f))
        }
        assertFalse("behind", ground.sees(0f, -5000f, 100f))
        assertFalse("to the side", ground.sees(9000f, 500f, 100f))
    }

    @Test
    fun `a long road is drawn in pieces, none of it lost`() {
        val road = Strand(floatArrayOf(0f, 0f, 0f, 1000f, 50f, 1000f))
        val pieces = road.chopped(300f)
        assertEquals(4, pieces.size)
        for (i in 1 until pieces.size) assertArrayEquals(pieces[i - 1].points.takeLast(2).toFloatArray(), pieces[i].points.take(2).toFloatArray(), 0.01f)
        assertArrayEquals(floatArrayOf(50f, 1000f), pieces.last().points.takeLast(2).toFloatArray(), 0.01f)
        assertEquals(1, Strand(floatArrayOf(0f, 0f, 10f, 0f)).chopped(300f).size)
    }

    @Test
    fun `the road is cut where the phone says it is`() {
        // The phone's metres are not the map's: 110 of them to 100 here.
        val road = RoadLine(floatArrayOf(0f, 0f, 100f, 0f, 100f, 100f), floatArrayOf(0f, 110f, 220f))
        assertEquals(50f, road.x(55f), 0.01f)
        assertArrayEquals(floatArrayOf(50f, 0f, 100f, 0f, 100f, 50f), road.part(55f, 165f), 0.01f)
        assertArrayEquals(floatArrayOf(100f, 100f, 100f, 100f), road.part(220f, 500f), 0.01f)
    }

    @Test
    fun `the sun is where the almanac has it`() {
        fun height(lat: Double, lon: Double, at: String) = Sky.sunHeight(lat, lon, Instant.parse(at).toEpochMilli())
        assertEquals("overhead at the equinox", 90.0, height(0.0, 1.9, "2026-03-20T12:00:00Z"), 1.0)
        assertEquals("Greenwich, midsummer noon", 61.9, height(51.48, 0.0, "2026-06-21T12:02:00Z"), 1.0)
        assertEquals("Tokyo, midwinter noon", 30.9, height(35.68, 139.76, "2026-12-22T02:39:00Z"), 1.0)
        assertEquals("the pole, all day", 23.4, height(90.0, 0.0, "2026-06-21T03:00:00Z"), 1.0)
        assertEquals(1f, Sky.darkness(51.48, 0.0, Instant.parse("2026-12-22T00:00:00Z").toEpochMilli()))
        assertEquals(0f, Sky.darkness(51.48, 0.0, Instant.parse("2026-12-22T12:00:00Z").toEpochMilli()))
    }
}
