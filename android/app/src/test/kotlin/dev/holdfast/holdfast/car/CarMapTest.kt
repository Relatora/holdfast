package dev.holdfast.holdfast.car

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import org.robolectric.RuntimeEnvironment
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

/**
 * Draws the car's map for real and leaves the pictures in
 * build/app/car-*.png to be looked at.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = android.app.Application::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class CarMapTest {
    @After
    fun forget() {
        CarLink.receive("detached", null)
    }

    private fun picture(name: String, scene: String, colors: CarColors): Bitmap {
        val map = CarMap(RuntimeEnvironment.getApplication())
        map.colors = colors
        val listener = CarLink.Listener(map::update)
        CarLink.listen(listener)
        Recording.play(scene)
        CarLink.unlisten(listener)
        val bitmap = Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888)
        // The car's card takes the left; the map is told to keep clear of it.
        map.draw(Canvas(bitmap), Rect(430, 90, 1180, 720), 1.33f)
        save(name, bitmap)
        return bitmap
    }

    private fun save(name: String, bitmap: Bitmap) =
        File("../../build/car-$name.png").apply { parentFile!!.mkdirs() }.outputStream().use {
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
        }

    private fun colors(bitmap: Bitmap): Set<Int> {
        val pixels = IntArray(bitmap.width * bitmap.height)
        bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
        return pixels.toSet()
    }

    @Test
    fun `draws streets, clouds, the road and you`() {
        for ((look, palette) in listOf("dusk" to CarColors.dusk, "day" to CarColors.day)) {
            val guiding = colors(picture("guiding-$look", "guiding", palette))
            for (color in listOf(palette.land, palette.street, palette.road, palette.route, palette.clear)) {
                assertTrue("$look lacks ${Integer.toHexString(color)}", color in guiding)
            }
            val looking = colors(picture("looking-$look", "looking", palette))
            assertTrue(palette.route !in looking)
        }
    }

    @Test
    fun `night vision has no colour but red`() {
        for (scene in listOf("guiding", "looking")) {
            for (color in colors(picture("$scene-night", scene, CarColors.night))) {
                val green = color shr 8 and 0xFF
                val blue = color and 0xFF
                assertTrue(Integer.toHexString(color), green <= 0x40 && blue <= 0x08)
            }
        }
    }

    @Test
    fun `writes no street name under you`() {
        fun looking(streets: (Double, Double) -> List<Map<String, Any>>): Bitmap {
            val map = CarMap(RuntimeEnvironment.getApplication())
            val listener = CarLink.Listener(map::update)
            CarLink.listen(listener)
            Recording.play("looking") { method, sent ->
                if (method == "streets") sent["names"] = CarLink.now!!.let { streets(it.lat, it.lon) }
            }
            CarLink.unlisten(listener)
            return Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888)
                .also { map.draw(Canvas(it), Rect(430, 90, 1180, 720), 1.33f) }
        }
        val without = looking { _, _ -> emptyList() }
        val underYou = looking { lat, lon -> listOf(mapOf("name" to "Albert Street", "lat" to lat, "lon" to lon)) }
        val beside = looking { lat, lon -> listOf(mapOf("name" to "Albert Street", "lat" to lat + 0.004, "lon" to lon)) }
        assertTrue(without.sameAs(underYou))
        assertTrue("a name beside you is drawn", !without.sameAs(beside))
    }

    @Test
    fun `an unconfirmed report looks different from a confirmed one`() {
        fun looking(confirmed: Boolean): Bitmap {
            val map = CarMap(RuntimeEnvironment.getApplication())
            val listener = CarLink.Listener(map::update)
            CarLink.listen(listener)
            Recording.play("looking")
            // The same report, so only the marker can differ.
            val now = CarLink.now!!
            val report = mapOf(
                "id" to "fire", "label" to "Fire", "confirmed" to confirmed, "lat" to now.lat + 0.003, "lon" to now.lon,
                "radius" to 0.0, "cloud" to DoubleArray(0), "soon" to DoubleArray(0),
            )
            CarLink.receive("hazards", listOf(report))
            CarLink.unlisten(listener)
            return Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888)
                .also { map.draw(Canvas(it), Rect(430, 90, 1180, 720), 1.33f) }
        }
        val confirmed = looking(true)
        val unconfirmed = looking(false)
        save("confirmed", confirmed)
        save("unconfirmed", unconfirmed)
        assertTrue(confirmed.sameAs(looking(true)))
        assertTrue(!confirmed.sameAs(unconfirmed))
    }

    @Test
    fun `draws nothing but land before the phone has spoken`() {
        val map = CarMap(RuntimeEnvironment.getApplication())
        val bitmap = Bitmap.createBitmap(100, 100, Bitmap.Config.ARGB_8888)
        map.draw(Canvas(bitmap), Rect(0, 0, 100, 100), 1f)
        assertEquals(setOf(map.colors.land), colors(bitmap))
    }
}
