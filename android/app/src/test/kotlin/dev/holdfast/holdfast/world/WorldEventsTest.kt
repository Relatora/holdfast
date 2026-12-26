package dev.holdfast.holdfast.world

import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The widget's events against what the app makes of them (test/centre/world_widget_test.dart). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = android.app.Application::class)
class WorldEventsTest {
    private fun file(name: String) = checkNotNull(javaClass.getResource("/world/$name")).readText()
    private val picture = checkNotNull(WorldPicture.read(file("picture.json")))

    @Test
    fun `has the words and the order of the app`() {
        val expected = JSONArray(file("expected.json"))
        val events = picture.events(picture.now)
        for (i in 0 until expected.length()) {
            val app = expected.getJSONObject(i)
            val here = events[i]
            assertEquals(app.getString("id"), here.id)
            assertEquals(app.getString("kind"), here.kind)
            assertEquals(app.getString("title"), here.title)
            assertEquals(app.getString("detail"), here.detail)
            assertEquals(app.getDouble("lat"), here.lat, 1e-5)
            assertEquals(app.getDouble("lon"), here.lon, 1e-5)
        }
        assertEquals(expected.length(), events.size)
    }

    @Test
    fun `leaves out what isn't watched, and minds the order`() {
        assertTrue(picture.events(picture.now, without = setOf("quake")).none { it.kind == "quake" })
        val usual = picture.events(picture.now).indexOfFirst { it.kind == "solar" }
        val first = picture.events(picture.now, order = listOf("solar")).indexOfFirst { it.kind == "solar" }
        assertTrue("$first after $usual", first < usual)
    }

    @Test
    fun `turns to no more than two of a kind`() {
        val five = WorldPicture.biggest(picture.events(picture.now), 5)
        assertEquals(5, five.size)
        assertTrue(five.groupingBy { it.kind }.eachCount().values.all { it <= 2 })
        assertTrue(five.none { it.isMinor })
    }

    @Test
    fun `an answer that is none is nothing`() {
        for (text in listOf("", "[]", "{}", "<html>", """{"now": "soon", "events": []}""")) assertNull(WorldPicture.read(text))
    }
}
