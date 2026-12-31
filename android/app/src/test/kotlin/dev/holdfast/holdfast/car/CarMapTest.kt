package dev.holdfast.holdfast.car

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.drawable.BitmapDrawable
import android.graphics.Color
import android.graphics.Rect
import android.graphics.RectF
import android.os.SystemClock
import org.robolectric.RuntimeEnvironment
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

/**
 * Draws the car's map for real and leaves the pictures in
 * build/app/car-*.png to be looked at.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = android.app.Application::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class CarMapTest {
    private companion object {
        /** Every category of place in lib/pois/poi.dart, and what the car names itself. */
        val ICONS = listOf(
            "bigbox", "grocery", "hardware", "outdoor", "medical", "water", "fuel", "shelter", "airport", "parking",
            "home", "work", "other", "street", "nearest", "recent", "search", "go", "add", "order", "voice", "tones", "off", "end", "up", "bin",
            // What is reported on the road (lib/placement/place_flow.dart), and what stands for the rest.
            "trafficJam", "police", "crash", "roadObject", "stoppedVehicle", "roadBlocked", "roadworks", "roadWeather",
            "fire", "flood", "powerLines", "gasLeak", "peopleHurt", "chemicalSpill", "hazard",
        )

        /** The car's card takes the left; the map is told to keep clear of it. */
        val AREA = Rect(430, 90, 1180, 720)

        /** Sarnia in the middle of a day, as the sun sets, and at night. */
        const val NOON = 1_780_333_200_000
        const val SUNSET = 1_780_362_600_000
        const val MIDNIGHT = 1_780_376_400_000
    }

    @After
    fun forget() {
        CarLink.receive("detached", null)
    }

    private fun picture(
        name: String,
        scene: String,
        colors: CarColors,
        overview: Boolean = false,
        time: Long = SUNSET,
        zoom: Float = 1f,
        change: (String, MutableMap<Any?, Any?>) -> Unit = { _, _ -> },
    ): Bitmap {
        val map = CarMap(RuntimeEnvironment.getApplication())
        map.colors = colors
        map.clock = { time }
        map.overview = overview
        val listener = CarLink.Listener(map::update)
        CarLink.listen(listener)
        Recording.play(scene, change)
        CarLink.unlisten(listener)
        if (zoom != 1f) map.zoomBy(zoom)
        val bitmap = Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888)
        map.draw(Canvas(bitmap), AREA, 1.33f)
        save(name, bitmap)
        return bitmap
    }

    private fun save(name: String, bitmap: Bitmap) =
        File("../../build/car-$name.png").apply { parentFile!!.mkdirs() }.outputStream().use {
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
        }

    /** The tiles of the Colours page: on a light list and a dark one, by day, after dark and kept the other way. */
    @Test
    fun `every theme has a picture of its own, and a tick when it is picked`() {
        val pictures = LookPictures()
        val rows = listOf(0xFFF1F3F4.toInt() to false, 0xFF1C1F22.toInt() to true, 0xFFF1F3F4.toInt() to true, 0xFF1C1F22.toInt() to false)
        val sheet = Bitmap.createBitmap(150 * CarTheme.entries.size, 300 * rows.size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(sheet)
        rows.forEachIndexed { i, (list, dark) ->
            val top = 300f * i
            canvas.drawRect(0f, top, sheet.width.toFloat(), top + 300, Paint().apply { color = list })
            CarTheme.entries.forEachIndexed { x, theme ->
                val look = if (dark) theme.dusk else theme.day
                canvas.drawBitmap(pictures.draw(look, picked = false), 150f * x + 11, top + 11, null)
                canvas.drawBitmap(pictures.draw(look, picked = true), 150f * x + 11, top + 161, null)
            }
        }
        save("looks", sheet)
        for (looks in listOf(CarTheme.entries.map { it.day }, CarTheme.entries.map { it.dusk })) {
            for (picked in listOf(false, true)) {
                val drawn = looks.map { pictures.draw(it, picked) }
                for (i in drawn.indices) for (j in 0 until i) assertFalse("$i and $j", drawn[i].sameAs(drawn[j]))
            }
            for (look in looks) assertFalse(pictures.draw(look, false).sameAs(pictures.draw(look, true)))
        }
    }

    /** Every tile of the Report page, as on the car's dark panel. */
    @Test
    fun `the Report page has a picture in colour for each kind`() {
        val app = RuntimeEnvironment.getApplication()
        val films = app.assets.list("car/signs")!!.map { it.removeSuffix(".webp") }
        assertTrue(films.size >= 28)
        for ((look, palette) in listOf("day" to CarTheme.SUNNY.day, "night" to CarTheme.nightVision)) {
            val pictures = ReportPictures(app)
            val names = listOf("light", "stop") + films
            val sheet = Bitmap.createBitmap(1120, 700, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(sheet).apply { drawColor(0xFF232528.toInt()) }
            for ((i, name) in names.withIndex()) {
                val icon = pictures.of(name, palette)
                assertSame("$look $name is made once", icon, pictures.of(name, palette))
                val picture = (icon.icon!!.loadDrawable(app) as BitmapDrawable).bitmap
                assertTrue("$look $name has only ${colors(picture).size} colours", colors(picture).size > 40)
                canvas.drawBitmap(picture, 6f + i % 8 * 140, 6f + i / 8 * 140, null)
            }
            save("report-$look", sheet)
        }
    }

    private fun colors(bitmap: Bitmap): Set<Int> {
        val pixels = IntArray(bitmap.width * bitmap.height)
        bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
        return pixels.toSet()
    }

    /** Hardly to be told apart. */
    private fun near(a: Int, b: Int) = listOf(0, 8, 16).all { abs((a shr it and 0xFF) - (b shr it and 0xFF)) < 20 }

    @Test
    fun `draws streets, clouds, the road and you`() {
        for ((look, palette) in listOf("dusk" to CarTheme.SUNNY.dusk, "day" to CarTheme.SUNNY.day)) {
            val guiding = colors(picture("guiding-$look", "guiding", palette))
            for (color in listOf(palette.land, palette.street, palette.road, palette.text)) {
                assertTrue("$look lacks ${Integer.toHexString(color)}", color in guiding)
            }
            // Your road is on its way from one colour to the other everywhere.
            assertTrue("$look lacks your road", guiding.any { near(it, palette.route) })
            val looking = colors(picture("looking-$look", "looking", palette))
            assertTrue("$look lacks the river", palette.water in looking)
            assertTrue("$look lacks the parks", palette.green in looking)
            assertFalse(looking.any { near(it, palette.route) })
        }
    }

    @Test
    fun `a planned trip shows whole, with what comes after the stop quieter`() {
        val palette = CarTheme.SUNNY.dusk
        val whole = colors(picture("planned", "planned", palette, overview = true))
        assertTrue(palette.route in whole)
        assertTrue("the way on from the stop", palette.later in whole)
        assertTrue("not on the map of where you are", palette.route !in colors(picture("planned-closed", "planned", palette)))
    }

    @Test
    fun `the road runs to a horizon under the sky of the hour`() {
        val palette = CarTheme.SUNNY.dusk
        val sunset = picture("guiding-sunset", "guiding", palette)
        val night = picture("guiding-midnight", "guiding", palette, time = MIDNIGHT)
        fun light(color: Int) = (color shr 16 and 0xFF) + (color shr 8 and 0xFF) + (color and 0xFF)
        // Beside the compass, just over the horizon.
        val (x, y) = AREA.left + 5 to AREA.top + AREA.height() / 4 - 3
        assertTrue(light(sunset.getPixel(x, y)) > 2 * light(night.getPixel(x, y)))
        // A day palette at night, as a car can be set to: still a day sky.
        assertEquals(
            picture("day", "guiding", CarTheme.SUNNY.day, time = NOON).getPixel(x, y),
            picture("day", "guiding", CarTheme.SUNNY.day, time = MIDNIGHT).getPixel(x, y),
        )
        // Looking around is flat: no sky.
        assertTrue(light(picture("looking-dusk", "looking", palette).getPixel(x, y)) < light(sunset.getPixel(x, y)))
        for (theme in CarTheme.entries) {
            picture("theme-${theme.name.lowercase()}", "guiding", theme.dusk)
            picture("theme-${theme.name.lowercase()}-day", "guiding", theme.day)
        }
    }

    @Test
    fun `you are what you picked on the phone, in its colour`() {
        val amber = 0xFFFFB627.toInt()
        assertTrue(amber in colors(picture("guiding-day", "guiding", CarTheme.SUNNY.day)))
        assertFalse("a dot while looking", amber in colors(picture("looking-day", "looking", CarTheme.SUNNY.day)))
    }

    @Test
    fun `every picture a list can ask for is there`() {
        val signs = CarIcons.Signs(CarTheme.FOREST.day)
        val sheet = Bitmap.createBitmap(8 * 140, 6 * 140, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(sheet).apply { drawColor(CarTheme.FOREST.day.land) }
        val plain = signs.sign("address").icon!!.bitmap!!
        ICONS.forEachIndexed { i, name ->
            val picture = signs.sign(name).icon!!.bitmap!!
            canvas.drawBitmap(picture, i % 8 * 140f, i / 8 * 140f, null)
            assertFalse("$name has no picture of its own", picture.sameAs(plain))
        }
        canvas.drawBitmap(signs.sign("address").icon!!.bitmap!!, 0f, 700f, null)
        canvas.drawBitmap(signs.number(3).icon!!.bitmap!!, 140f, 700f, null)
        canvas.drawBitmap(signs.quiet("home").icon!!.bitmap!!, 280f, 700f, null)
        save("signs", sheet)
    }

    @Test
    fun `shows your speed beside the limit, and the signs down the road`() {
        val stopRed = 0xFFC4122F.toInt()
        val lamp = 0xFF3DDC74.toInt()
        val palette = CarTheme.SUNNY.day
        fun driving(name: String, colors: CarColors = palette, limit: Int?, over: Boolean = false, plate: Boolean = true) =
            picture("speed-$name", "guiding", colors) { method, sent ->
                if (method == "now") {
                    if (limit == null) sent.remove("limit") else sent["limit"] = limit
                    sent["over"] = over
                    sent["plate"] = plate
                }
                if (method == "route") {
                    // At the corner ahead.
                    sent[if (over) "stop" else "light"] = doubleArrayOf(1130.0)
                    sent.remove(if (over) "light" else "stop")
                    sent.remove("rail") // Red too.
                }
            }
        /** Where your speed is written, and the limit's sign. */
        fun Bitmap.corner() = colors(Bitmap.createBitmap(this, AREA.left, AREA.bottom - 130, 220, 130))
        val within = driving("plate", limit = 50)
        val over = driving("over", limit = 40, over = true)
        assertTrue(lamp in colors(within) && stopRed !in colors(within))
        assertTrue(stopRed in colors(over) && lamp !in colors(over))
        assertFalse(stopRed in within.corner())
        assertTrue("over the limit", stopRed in over.corner())
        assertTrue("a red ring", stopRed in driving("ring", limit = 50, plate = false).corner())
        assertFalse("no limit known, no sign", driving("unknown", limit = null).sameAs(within))
        for (color in colors(driving("night", CarTheme.nightVision, limit = 40, over = true, plate = false))) {
            assertTrue(Integer.toHexString(color), (color shr 8 and 0xFF) <= 0x40 && (color and 0xFF) <= 0x08)
        }
    }

    @Test
    fun `the lights go on for as long as the road can be seen`() {
        /** The map with a green lamp on each of these places along the road, and how many it shows. */
        fun lamps(name: String, zoom: Float, vararg along: Double): Int {
            val picture = picture("lights-$name", "guiding", CarTheme.SUNNY.day, zoom = zoom) { method, sent ->
                if (method == "route") {
                    sent["light"] = along
                    sent.remove("stop")
                }
            }
            val lamp = 0xFF3DDC74.toInt()
            var found = 0
            for (x in 1 until picture.width) for (y in 1 until picture.height) {
                if (picture.getPixel(x, y) == lamp && picture.getPixel(x - 1, y) != lamp && picture.getPixel(x, y - 1) != lamp) found++
            }
            return found
        }
        val none = lamps("none", 0.2f)
        assertTrue("further than the next few streets", lamps("far", 0.2f, 2900.0) > none)
        val some = lamps("some", 0.2f, 700.0, 1100.0)
        assertTrue("and more than a few", lamps("many", 0.2f, 700.0, 1100.0, 1500.0, 1900.0, 2300.0, 2700.0, 3100.0) > some)
        assertEquals("those behind you are gone", none, lamps("behind", 0.2f, 0.0))
    }

    @Test
    fun `warns of a stop sign and a railway crossing, large`() {
        val palette = CarTheme.SUNNY.dusk
        fun near(name: String, kind: String?, colors: CarColors = palette) = picture("ahead-$name", "guiding", colors) { method, sent ->
            if (method == "now" && kind != null) sent["sign"] = mapOf("kind" to kind, "meters" to 84.0)
        }
        /** The corner it goes to. */
        fun Bitmap.warned() = colors(Bitmap.createBitmap(this, AREA.left, AREA.top, 320, 130))
        val none = near("none", null)
        assertTrue(0xFFC4122F.toInt() in near("stop", "stop").warned())
        assertTrue(0xFFFFC52E.toInt() in near("rail", "rail").warned())
        assertTrue("a sign this car doesn't know is no reason to stop", near("other", "yield").sameAs(none))
        // Traffic lights are only a nudge: a smaller plate, and not in a colour that shouts.
        val light = near("light", "light")
        assertFalse(light.sameAs(none))
        assertTrue(0xFF2B333B.toInt() in light.warned())
        assertFalse(0xFFFFC52E.toInt() in light.warned())
        // Its words, right of the picture of the lights.
        val words = Bitmap.createBitmap(near("night-light", "light", CarTheme.nightVision), 522, 108, 100, 72)
        assertTrue("they can be read at night", words.count(CarTheme.nightVision.text) > 300)
        for (kind in listOf("rail", "light")) for (color in colors(near("night-$kind", kind, CarTheme.nightVision))) {
            assertTrue(Integer.toHexString(color), (color shr 8 and 0xFF) <= 0x40 && (color and 0xFF) <= 0x08)
        }
    }

    @Test
    fun `a railway crossing stands on the road`() {
        val palette = CarTheme.SUNNY.day
        val road = picture("crossing", "guiding", palette) { method, sent ->
            if (method == "route") sent["rail"] = doubleArrayOf(1130.0)
        }
        assertFalse(road.sameAs(picture("no-crossing", "guiding", palette)))
    }

    @Test
    fun `everything has its place on a small map, beside the music or below a card`() {
        val map = CarMap(RuntimeEnvironment.getApplication())
        map.colors = CarTheme.SUNNY.dusk
        map.clock = { SUNSET }
        val listener = CarLink.Listener(map::update)
        CarLink.listen(listener)
        Recording.play("guiding") { method, sent ->
            if (method == "now") {
                sent["speed"] = 63.0
                sent["limit"] = 50
                sent["over"] = true
                sent["sign"] = mapOf("kind" to "stop", "meters" to 120.0)
            }
        }
        CarLink.unlisten(listener)
        assertNotNull(CarLink.now!!.speed)
        assertNotNull(CarLink.now!!.sign)
        for (dp in listOf(1f, 1.33f, 2f)) for (wide in listOf(210, 260, 320, 400, 560, 900)) for (high in listOf(190, 240, 320, 480, 800)) {
            // All of the screen, or what cards and the music leave of it.
            for ((left, top) in listOf(0 to 0, 300 to 60)) {
                val area = Rect(left, top, left + (wide * dp).toInt(), top + (high * dp).toInt())
                val bitmap = Bitmap.createBitmap(area.right + left / 3, area.bottom + top / 3, Bitmap.Config.ARGB_8888)
                map.draw(Canvas(bitmap), area, dp)
                val name = "$wide by $high at $dp, from $left, $top"
                assertEquals(name, 3, map.kept.size)
                for (box in map.kept) assertTrue("$name: $box is cut off", RectF(area).contains(box))
                for ((i, one) in map.kept.withIndex()) for (other in map.kept.drop(i + 1)) {
                    assertFalse("$name: $one is over $other", RectF.intersects(one, other))
                }
                for ((way, tag) in map.tags.withIndex()) if (!tag.isEmpty) {
                    assertTrue("$name: $tag is cut off", RectF(area).contains(tag))
                    assertEquals(name, way, map.tagAt(tag.centerX(), tag.centerY()))
                }
                assertNull(name, map.tagAt(area.right - 1f, area.bottom - 1f))
                if (left == 0 && dp == 1.33f && (wide to high) in listOf(210 to 190, 320 to 480, 400 to 240, 900 to 480)) save("small-$wide-$high", bitmap)
            }
        }
    }

    @Test
    fun `roadworks, slow and standing traffic and a closed road lie on the road, each with its own look`() {
        for (theme in CarTheme.entries) for ((look, palette) in listOf("day" to theme.day, "dusk" to theme.dusk)) {
            val seen = colors(traffic("traffic-${theme.name.lowercase()}-$look", palette))
            for (color in listOf(palette.slow, palette.slowCars, palette.standing, palette.standingCars)) {
                assertTrue("$theme by $look lacks ${Integer.toHexString(color)}", color in seen)
            }
        }
        for (color in colors(traffic("traffic-night", CarTheme.nightVision))) {
            assertTrue(Integer.toHexString(color), (color shr 8 and 0xFF) <= 0x40 && (color and 0xFF) <= 0x08)
        }
        traffic("traffic-planned", CarTheme.SUNNY.dusk, "planned")
    }

    @Test
    fun `traffic is forgotten with the road it was on`() {
        Recording.play("guiding")
        CarLink.receive("traffic", doubleArrayOf(0.0, 100.0, 1.0))
        assertEquals(CarTraffic.Kind.SLOW, CarLink.traffic.single().kind)
        CarLink.receive("route", null)
        assertTrue(CarLink.traffic.isEmpty())
    }

    /** The picture with all of it one after the other, from just ahead of you. */
    private fun traffic(name: String, palette: CarColors, scene: String = "guiding"): Bitmap {
        val map = CarMap(RuntimeEnvironment.getApplication())
        map.colors = palette
        map.clock = { SUNSET }
        map.overview = scene == "planned"
        val listener = CarLink.Listener(map::update)
        CarLink.listen(listener)
        Recording.play(scene)
        val here = if (scene == "planned") 0.0 else CarLink.now!!.along
        CarLink.receive("traffic", doubleArrayOf(here + 90, here + 200, 0.0, here + 200, here + 380, 1.0, here + 380, here + 560, 2.0, here + 560, here + 900, 3.0))
        CarLink.unlisten(listener)
        val bitmap = Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888)
        map.draw(Canvas(bitmap), AREA, 1.33f)
        save(name, bitmap)
        return bitmap
    }

    @Test
    fun `other ways are fainter than yours, and a press on their tag takes one`() {
        val map = CarMap(RuntimeEnvironment.getApplication())
        val asked = mutableListOf<Pair<String, Any?>>()
        CarLink.ask = { what, arguments, _ -> asked += what to arguments }
        map.colors = CarTheme.SUNNY.dusk
        map.clock = { SUNSET }
        val listener = CarLink.Listener(map::update)
        CarLink.listen(listener)
        Recording.play("guiding")
        CarLink.unlisten(listener)
        val bitmap = Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888)
        map.draw(Canvas(bitmap), AREA, 1.33f)
        save("ways", bitmap)
        assertTrue("recorded with some", CarLink.ways.isNotEmpty())
        assertTrue(CarTheme.SUNNY.dusk.later in colors(bitmap))

        // The whole map is pressed on: the tags answer, each for its own way.
        for (x in 0 until 1280 step 12) for (y in 0 until 720 step 12) map.onClick(x.toFloat(), y.toFloat())
        assertTrue(asked.isNotEmpty())
        assertTrue(asked.all { it.first == "takeWay" && it.second as Int in CarLink.ways.indices })

        // With only the road left there is nothing to press.
        asked.clear()
        CarLink.receive("ways", emptyList<Any>())
        map.update("ways")
        map.draw(Canvas(bitmap), AREA, 1.33f)
        for (x in 0 until 1280 step 12) for (y in 0 until 720 step 12) map.onClick(x.toFloat(), y.toFloat())
        assertTrue(asked.isEmpty())
    }

    @Test
    fun `your own mark answers a press, and nobody else's does`() {
        val map = CarMap(RuntimeEnvironment.getApplication())
        CarLink.ask = { _, _, _ -> }
        map.colors = CarTheme.SUNNY.dusk
        map.clock = { SUNSET }
        val pressed = mutableListOf<String>()
        map.onMine = { pressed += it.id }
        val listener = CarLink.Listener(map::update)
        CarLink.listen(listener)
        Recording.play("guiding")
        CarLink.unlisten(listener)
        val bitmap = Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888)
        fun pressAll() {
            map.draw(Canvas(bitmap), AREA, 1.33f)
            for (x in 0 until 1280 step 12) for (y in 0 until 720 step 12) map.onClick(x.toFloat(), y.toFloat())
        }
        assertTrue("recorded with some", CarLink.hazards.isNotEmpty())
        pressAll()
        assertTrue(pressed.isEmpty())

        // Two ahead of you, one of them yours.
        val you = CarLink.now!!
        val ahead = Math.toRadians(you.heading.toDouble())
        fun report(id: String, meters: Double, right: Double, mine: String?) = mapOf(
            "id" to id, "kind" to if (mine == null) "crash" else "police", "label" to if (mine == null) "Crash, not confirmed" else "$mine, yours", "confirmed" to false, "mine" to mine,
            "lat" to you.lat + (meters * cos(ahead) - right * sin(ahead)) / 111_320,
            "lon" to you.lon + (meters * sin(ahead) + right * cos(ahead)) / (111_320 * cos(Math.toRadians(you.lat))),
            "radius" to 10.0, "cloud" to DoubleArray(0), "soon" to DoubleArray(0),
        )
        CarLink.receive("hazards", listOf(report("theirs", 90.0, 170.0, null), report("mine", 330.0, -110.0, "Police activity")))
        map.update("hazards")
        pressAll()
        save("mine", bitmap)
        assertEquals(setOf("mine"), pressed.toSet())
        val mark = map.mine.single()
        assertEquals("Police activity", mark.title)
        assertEquals("a finger's width beside it", mark, map.mineAt(mark.box.centerX() + 30, mark.box.centerY()))
        assertNull(map.mineAt(mark.box.centerX() + 200, mark.box.centerY()))
    }

    @Test
    fun `every hazard has its own sign, hollow until it is confirmed`() {
        val map = CarMap(RuntimeEnvironment.getApplication())
        CarLink.ask = { _, _, _ -> }
        map.clock = { SUNSET }
        val listener = CarLink.Listener(map::update)
        CarLink.listen(listener)
        Recording.play("looking")
        CarLink.unlisten(listener)
        val you = CarLink.now!!
        val kinds = listOf(
            "fire", "flood", "roadBlocked", "powerLines", "gasLeak", "chemicalSpill", "structuralCollapse",
            "unrest", "contaminatedWater", "police", "peopleHurt", "volcanicAsh", "volcanicEruption", "earthquake",
            "lava", "tsunami", "nuclearDetonation", "radiation", "leadDust", "emp", "noInternet",
            "trafficJam", "crash", "stoppedVehicle", "roadObject", "roadworks", "roadWeather", "other",
        )
        fun draw(name: String, colors: CarColors, confirmed: Boolean): Bitmap {
            CarLink.receive("hazards", kinds.mapIndexed { i, kind ->
                mapOf(
                    "id" to kind, "kind" to kind, "label" to kind, "confirmed" to confirmed, "radius" to 1.0,
                    // Yours, as the map tells where those are.
                    "mine" to kind,
                    "lat" to you.lat + (1.5 - i / 7) * 0.0052, "lon" to you.lon + (i % 7 - 3) * 0.0056,
                    "cloud" to DoubleArray(0), "soon" to DoubleArray(0),
                )
            })
            map.update("hazards")
            map.colors = colors
            val bitmap = Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888)
            map.draw(Canvas(bitmap), AREA, 1.33f)
            save("signs-$name", bitmap)
            return bitmap
        }
        for ((name, colors) in listOf("dusk" to CarTheme.SUNNY.dusk, "day" to CarTheme.SUNNY.day, "night" to CarTheme.nightVision)) {
            val solid = draw(name, colors, true)
            val hollow = draw("$name-hollow", colors, false)
            for (kind in kinds) {
                val at = map.mine.single { it.id == kind }.box
                fun around(b: Bitmap) = Bitmap.createBitmap(b, at.left.toInt(), at.top.toInt(), at.width().toInt(), at.height().toInt())
                assertTrue("$kind, $name", colors(around(solid)).size > 40)
                if (name != "night") assertTrue("$kind, $name, whole", around(solid).count(HazardSigns.color(kind, colors)) > 20)
                assertTrue("$kind, $name, hollow", around(solid).unlike(around(hollow)) > if (name == "night") 6 else 12)
            }
        }
    }

    @Test
    fun `the signs move while you stand, and hold still while you drive`() {
        fun moves(stopped: Boolean, silence: Long = 3000): Boolean {
            val map = CarMap(RuntimeEnvironment.getApplication())
            CarLink.ask = { _, _, _ -> }
            map.clock = { SUNSET }
            val listener = CarLink.Listener(map::update)
            CarLink.listen(listener)
            Recording.play("looking") { what, sent -> if (what == "now") sent["stopped"] = stopped }
            CarLink.unlisten(listener)
            SystemClock.setCurrentTimeMillis(SystemClock.uptimeMillis() + silence)
            val you = CarLink.now!!
            CarLink.receive("hazards", listOf(mapOf(
                "id" to "p", "kind" to "police", "label" to "Police", "confirmed" to true, "radius" to 1.0,
                "lat" to you.lat + 0.0005, "lon" to you.lon - 0.0008, "cloud" to DoubleArray(0), "soon" to DoubleArray(0),
            )))
            map.update("hazards")
            val seen = (0 until 6).map {
                SystemClock.setCurrentTimeMillis(SystemClock.uptimeMillis() + 200)
                Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888).also { b -> map.draw(Canvas(b), AREA, 1.33f) }
            }
            if (stopped && silence < 5000) save("stopped", seen[1])
            return seen.any { !it.sameAs(seen[0]) }
        }
        assertTrue(moves(stopped = true))
        assertFalse(moves(stopped = false))
        assertFalse("no news for a while", moves(stopped = true, silence = 8000))
    }

    /** How far apart two pictures are, a pixel, on average: 0 to 255. */
    private fun Bitmap.unlike(other: Bitmap): Double {
        var sum = 0L
        for (y in 0 until height) for (x in 0 until width) {
            val a = getPixel(x, y)
            val b = other.getPixel(x, y)
            sum += abs(Color.red(a) - Color.red(b)) + abs(Color.green(a) - Color.green(b)) + abs(Color.blue(a) - Color.blue(b))
        }
        return sum / 3.0 / (width * height)
    }

    private fun Bitmap.count(color: Int): Int {
        val all = IntArray(width * height).also { getPixels(it, 0, width, 0, 0, width, height) }
        return all.count { it == color }
    }

    @Test
    fun `thanks for a report with a bubble that is gone in a moment`() {
        val map = CarMap(RuntimeEnvironment.getApplication())
        map.colors = CarTheme.SUNNY.dusk
        map.clock = { SUNSET }
        val listener = CarLink.Listener(map::update)
        CarLink.listen(listener)
        Recording.play("guiding")
        CarLink.unlisten(listener)
        SystemClock.setCurrentTimeMillis(SystemClock.uptimeMillis() + 5000)
        fun after(name: String, millis: Long): Bitmap {
            SystemClock.setCurrentTimeMillis(SystemClock.uptimeMillis() + millis)
            val bitmap = Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888)
            map.draw(Canvas(bitmap), AREA, 1.33f)
            save("cheer-$name", bitmap)
            return bitmap
        }
        val before = after("before", 0)
        map.cheer("police")
        val middle = after("large", 700)
        assertFalse(middle.sameAs(before))
        val dome = colors(Bitmap.createBitmap(middle, 740, 290, 130, 130))
        assertTrue("the red dome", dome.any { Color.red(it) > 190 && Color.green(it) < 50 && Color.blue(it) < 60 })
        after("leaving", 600)
        assertTrue("the map is back", after("gone", 300).sameAs(before))
    }

    @Test
    fun `night vision has no colour but red`() {
        for (scene in listOf("guiding", "looking", "planned")) {
            for (color in colors(picture("$scene-night", scene, CarTheme.nightVision, overview = scene == "planned"))) {
                val green = color shr 8 and 0xFF
                val blue = color and 0xFF
                assertTrue(Integer.toHexString(color), green <= 0x40 && blue <= 0x08)
            }
        }
    }

    /**
     * The picture with only [areas] and [lines] for water: shapes in metres
     * east and north of you.
     */
    private fun wet(
        name: String,
        areas: List<List<Pair<Int, Int>>>,
        lines: List<List<Pair<Int, Int>>> = emptyList(),
        streets: Boolean = false,
    ): Bitmap {
        val map = CarMap(RuntimeEnvironment.getApplication()).apply { colors = CarTheme.SUNNY.day }
        val listener = CarLink.Listener(map::update)
        CarLink.listen(listener)
        Recording.play("looking")
        val now = CarLink.now!!
        val nothing = mapOf("points" to DoubleArray(0), "ends" to IntArray(0))
        fun flat(shapes: List<List<Pair<Int, Int>>>) = mapOf(
            "points" to shapes.flatten().flatMap { (east, north) ->
                listOf(now.lat + north / 111_320.0, now.lon + east / (111_320.0 * cos(Math.toRadians(now.lat))))
            }.toDoubleArray(),
            "ends" to shapes.runningFold(0) { end, shape -> end + shape.size }.drop(1).toIntArray(),
        )
        CarLink.receive("hazards", emptyList<Any>())
        if (!streets) {
            CarLink.receive("streets", mapOf("street" to nothing, "road" to nothing, "highway" to nothing, "names" to emptyList<Any>()))
        }
        CarLink.receive("water", mapOf("areas" to flat(areas), "lines" to flat(lines)))
        CarLink.unlisten(listener)
        return Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888).also {
            map.draw(Canvas(it), AREA, 1.33f)
            save(name, it)
        }
    }

    private fun box(west: Int, south: Int, east: Int, north: Int) =
        listOf(west to south, west to north, east to north, east to south)

    /** The colour [east] and [north] metres from you, when only looking. */
    private fun Bitmap.at(east: Int, north: Int): Int {
        val pixels = AREA.height() * 0.72f / 1800
        return getPixel((AREA.exactCenterX() + east * pixels).toInt(), (AREA.exactCenterY() - north * pixels).toInt())
    }

    @Test
    fun `islands are dry, and where tiles overlap is wet`() {
        // One lake with an island, the way two tiles that overlap hold it.
        val picture = wet(
            "island",
            listOf(
                box(-900, 200, 550, 1100), box(300, 500, 550, 800).reversed(),
                box(450, 200, 1000, 1100), box(450, 500, 700, 800).reversed(),
            ),
        )
        val (land, water) = CarTheme.SUNNY.day.land to CarTheme.SUNNY.day.water
        assertEquals("the lake", water, picture.at(-400, 650))
        assertEquals("the overlap", water, picture.at(500, 350))
        for (east in listOf(350, 500, 650)) assertEquals("the island at $east", land, picture.at(east, 650))
        assertEquals("the shore", land, picture.at(-400, -300))
    }

    @Test
    fun `a narrow river is a line, and streets cross the water`() {
        val river = wet("river", emptyList(), listOf(listOf(-900 to 600, 900 to 600)))
        assertEquals(CarTheme.SUNNY.day.water, river.at(0, 600))
        assertEquals(CarTheme.SUNNY.day.land, river.at(0, 700))
        val picture = wet("bridges", listOf(box(-5000, -5000, 5000, 5000)), streets = true)
        val flood = colors(picture)
        assertTrue("streets lie on top", CarTheme.SUNNY.day.street in flood)
        // The edge of a name may blend into the very colour of the land.
        var dry = 0
        for (x in 0 until picture.width) for (y in 0 until picture.height) {
            if (picture.getPixel(x, y) == CarTheme.SUNNY.day.land) dry++
        }
        assertTrue("all of it is wet, but for $dry pixels", dry < 200)
    }

    @Test
    fun `the water stays where it is when the map starts from a new place`() {
        val map = CarMap(RuntimeEnvironment.getApplication()).apply { colors = CarTheme.SUNNY.day }
        val listener = CarLink.Listener(map::update)
        CarLink.listen(listener)
        var first = true
        // First far away, so that the real position moves the map's origin.
        Recording.play("looking") { method, sent ->
            if (method == "now" && first) {
                first = false
                val real = HashMap(sent)
                sent["lat"] = (sent["lat"] as Double) + 5
                CarLink.receive("now", sent)
                sent.putAll(real)
            }
        }
        CarLink.unlisten(listener)
        val moved = Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888)
        map.draw(Canvas(moved), AREA, 1.33f)
        CarLink.receive("detached", null)
        assertTrue(moved.sameAs(picture("looking-day", "looking", CarTheme.SUNNY.day)))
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
                "id" to "fire", "kind" to "fire", "label" to "Fire", "confirmed" to confirmed, "lat" to now.lat + 0.003, "lon" to now.lon,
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
