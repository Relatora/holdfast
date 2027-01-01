package dev.holdfast.holdfast.car

import android.Manifest
import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import android.graphics.RectF
import android.net.Uri
import android.os.Looper
import androidx.car.app.AppManager
import androidx.car.app.ScreenManager
import androidx.car.app.constraints.ConstraintManager
import androidx.car.app.model.Action
import androidx.car.app.model.CarColor
import androidx.car.app.model.GridItem
import androidx.car.app.model.GridTemplate
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.MessageTemplate
import androidx.car.app.model.OnClickDelegate
import androidx.car.app.model.Row
import androidx.car.app.model.SearchTemplate
import androidx.car.app.model.Template
import androidx.car.app.navigation.NavigationManager
import androidx.car.app.notification.CarAppExtender
import androidx.car.app.navigation.model.LaneDirection
import androidx.car.app.navigation.model.MapWithContentTemplate
import androidx.car.app.navigation.model.MessageInfo
import androidx.car.app.navigation.model.NavigationTemplate
import androidx.car.app.navigation.model.RoutingInfo
import androidx.car.app.OnDoneCallback
import androidx.car.app.testing.ScreenController
import androidx.car.app.testing.SessionController
import androidx.car.app.testing.TestAppManager
import androidx.car.app.testing.TestCarContext
import androidx.car.app.testing.TestScreenManager
import androidx.car.app.testing.navigation.TestNavigationManager
import androidx.lifecycle.Lifecycle
import org.robolectric.RuntimeEnvironment
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.Duration

/** The car's screens, played from a recording of the phone. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = android.app.Application::class)
class CarScreensTest {
    private val car = TestCarContext.createCarContext(RuntimeEnvironment.getApplication())
    private val app = car.getCarService(AppManager::class.java) as TestAppManager
    private val navigation = car.getCarService(NavigationManager::class.java) as TestNavigationManager
    private val screens = car.getCarService(ScreenManager::class.java) as TestScreenManager

    /** What was asked of the phone, and what it answers. */
    private val asked = mutableListOf<Pair<String, Any?>>()
    private var answer: Any? = null
    private val answers = mutableMapOf<String, Any?>()
    private val holdfast = HoldfastSession()
    private lateinit var session: SessionController

    @Before
    fun connect() {
        shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION)
        car.fakeHost // The host is there; the level is what a current car has.
        car.updateHandshakeInfo(androidx.car.app.HandshakeInfo("test", 7))
        CarLink.ask = { what, arguments, done ->
            asked += what to arguments
            done(if (what in answers) answers[what] else answer)
        }
        session = SessionController(holdfast, car, Intent()).moveToState(Lifecycle.State.RESUMED)
        show()
    }

    /** The test car doesn't bring a new screen up by itself. */
    private fun show() {
        ScreenController(screens.top).moveToState(Lifecycle.State.RESUMED)
    }

    @After
    fun leave() {
        session.moveToState(Lifecycle.State.DESTROYED)
        CarLink.receive("detached", null)
    }

    private fun template(): Template = screens.top.onGetTemplate()

    private fun map() = template() as NavigationTemplate

    private fun press(title: String) {
        val action = map().actionStrip!!.actions.first { it.title.toString() == title }
        click(action.onClickDelegate!!)
    }

    private fun click(delegate: OnClickDelegate) = delegate.sendClick(object : OnDoneCallback {})

    @Test
    fun `starts by itself, and only asks for the phone when that fails`() {
        val starting = template() as MessageTemplate
        assertTrue(starting.isLoading)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(31))
        val stuck = template() as MessageTemplate
        assertFalse(stuck.isLoading)
        assertTrue(stuck.message.toString().contains("waiting for your phone"))
        Recording.play("looking")
        assertTrue(template() is NavigationTemplate)
    }

    @Test
    fun `asks for location in the car, and goes on once it is allowed`() {
        val phone = shadowOf(RuntimeEnvironment.getApplication())
        phone.denyPermissions(Manifest.permission.ACCESS_FINE_LOCATION)
        Recording.play("looking")
        val asking = template() as MessageTemplate
        assertEquals("Allow location", asking.actions.single().title.toString())
        phone.grantPermissions(Manifest.permission.ACCESS_COARSE_LOCATION)
        assertTrue(template() is NavigationTemplate)
    }

    @Test
    fun `says what the phone's panel says, and offers the way out`() {
        Recording.play("looking")
        val card = map().navigationInfo as MessageInfo
        assertEquals(CarLink.now!!.headline, card.title.toString())
        fun buttons() = map().actionStrip!!.actions.map { it.title.toString() }
        play("looking", "state" to "clear")
        assertEquals(listOf("Search", "Places", "Report", "Way out"), buttons())
        play("looking", "state" to "soon")
        assertEquals(listOf("Way out", "Search", "Report", "Places"), buttons())
        press("Way out")
        assertEquals("wayOut", asked.last().first)
    }

    @Test
    fun `gives the next turn, and how much is left`() {
        Recording.play("guiding")
        val routing = map().navigationInfo as RoutingInfo
        assertEquals(CarLink.now!!.next!!.text, routing.currentStep!!.cue.toString())
        assertNotNull(routing.currentStep!!.maneuver!!.icon)
        val left = map().destinationTravelEstimate!!
        assertTrue(left.remainingTimeSeconds > 0)
        assertEquals(1, navigation.navigationStartedCount)
        assertEquals("Fire Station 4", navigation.tripsSent.last().destinations.single().name.toString())

        assertEquals(listOf("Trip", "Report", "Way out", "End"), map().actionStrip!!.actions.map { it.title.toString() })
        press("End")
        assertEquals("end", asked.last().first)
        Recording.play("looking")
        assertEquals(1, navigation.navigationEndedCount)
    }

    @Test
    fun `report stays in sight when the car hides its buttons, and so does the way out in danger`() {
        fun staying() = map().actionStrip!!.actions
            .filter { it.flags and Action.FLAG_IS_PERSISTENT != 0 }.map { it.title.toString() }
        for (scene in listOf("looking", "guiding")) {
            play(scene, "state" to "clear")
            assertEquals(listOf("Report"), staying())
            play(scene, "state" to "now")
            assertEquals(setOf("Report", "Way out"), staying().toSet())
            // Beside the music a car has room for the first three.
            val first = map().actionStrip!!.actions.take(3).map { it.title.toString() }
            assertTrue("$scene: $first", first.containsAll(staying()))
        }
        val wayOut = map().actionStrip!!.actions.first { it.title.toString() == "Way out" }
        assertEquals("on a trip the trip is the main button", 0, wayOut.flags and Action.FLAG_PRIMARY)
        // An older car can't keep one, and would refuse the page if asked to.
        level(4)
        assertEquals(emptyList<String>(), staying())
    }

    /** What the assistant hands over for "Hey Google…". */
    private fun hey(link: String, action: String = "androidx.car.app.action.NAVIGATE") {
        holdfast.onNewIntent(Intent(action, Uri.parse(link)))
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun asked(what: String) = asked.filter { it.first == what }.map { it.second }

    @Test
    fun `what is asked by voice waits for the app to be up`() {
        answer = mapOf("page" to "map")
        hey("geo:0,0?q=home")
        assertTrue(asked("hear").isEmpty())
        Recording.play("looking")
        assertEquals(listOf(mapOf("link" to "geo:0,0?q=home", "search" to false)), asked("hear"))
        Recording.play("looking")
        assertEquals("only once", 1, asked("hear").size)
    }

    @Test
    fun `the app may end once it has dealt with the car going, or doesn't answer`() {
        var ended = 0
        var answer: ((Any?) -> Unit)? = null
        CarLink.ask = { _, _, reply -> answer = reply }
        CarLink.carConnected(false) { ended++ }
        assertEquals("the parking spot isn't written down yet", 0, ended)
        answer!!(null)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(5))
        assertEquals("once, not again when the time is up", 1, ended)

        CarLink.carConnected(false) { ended++ }
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(2))
        assertEquals(1, ended)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(2))
        assertEquals("an app that has stopped isn't waited for", 2, ended)
        answer!!(null)
        assertEquals(2, ended)
    }

    @Test
    fun `nothing starts by itself a minute after it was asked for`() {
        hey("geo:0,0?q=home")
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(61))
        Recording.play("looking")
        assertTrue(asked("hear").isEmpty())
    }

    @Test
    fun `a place that could be several opens the search with the words in it`() {
        Recording.play("looking")
        answer = mapOf("page" to "search", "words" to "Main Street")
        hey("geo:0,0?q=Main+Street")
        assertTrue(screens.top is SearchScreen)
        assertEquals(mapOf("words" to "Main Street", "finished" to true), asked("search").last())
    }

    @Test
    fun `a stop that could be several places is added, and the trip goes on`() {
        Recording.play("guiding")
        answers["hear"] = mapOf("page" to "addStop", "words" to "coffee")
        answers["search"] = listOf(mapOf("id" to "a", "title" to "Coffee House", "detail" to "1 km", "icon" to "food"))
        hey("geo:0,0?q=coffee&intent=add_a_stop")
        show()
        val found = (template() as SearchTemplate).itemList!!.items.first() as Row
        click(found.onClickDelegate!!)
        assertEquals("a", asked("addStop").single())
        assertTrue(asked("plan").isEmpty())
    }

    @Test
    fun `shows what the phone answers, and stays where it is`() {
        Recording.play("guiding")
        press("Trip")
        show()
        val page = screens.top
        answer = mapOf("says" to "You get there at 5:42 PM.")
        hey("geo.action:?act=eta")
        assertEquals("You get there at 5:42 PM.", app.toastsShown.last().toString())
        assertTrue(screens.top === page)
        answer = mapOf("page" to "back")
        hey("geo.action:?act=go_back")
        assertTrue(screens.top is MapScreen)
        hey("geo.action:?act=go_back")
        assertTrue("the map is the last page", screens.top is MapScreen)
    }

    @Test
    fun `a new way ends the one that was being looked at first`() {
        Recording.play("planned")
        screens.push(TripScreen(car, screens.top as MapScreen))
        show()
        asked.clear()
        answer = mapOf("page" to "map")
        hey("geo:0,0?q=home")
        assertEquals("not after it: that would end the new one", listOf("end", "hear"), asked.map { it.first })
    }

    @Test
    fun `a search is told from a place to go to`() {
        Recording.play("looking")
        hey("geo:0,0?q=home", Intent.ACTION_VIEW)
        assertEquals(mapOf("link" to "geo:0,0?q=home", "search" to true), asked("hear").single())
    }

    @Test
    fun `other links are left alone`() {
        Recording.play("looking")
        hey("https://example.com/")
        assertTrue(asked("hear").isEmpty())
    }

    /** Changes what the phone says next. */
    private fun play(scene: String, vararg now: Pair<String, Any?>) =
        Recording.play(scene) { method, map -> if (method == "now") map.putAll(now) }

    private fun level(level: Int) = car.updateHandshakeInfo(androidx.car.app.HandshakeInfo("test", level))

    @Test
    fun `the card has the theme's colour, and amber or red when it matters`() {
        for (theme in CarTheme.entries) {
            for ((state, card) in listOf("clear" to theme.day.card, "soon" to theme.day.soonCard, "now" to theme.day.nowCard)) {
                play("looking", "state" to state, "theme" to theme.name.lowercase())
                val color = map().backgroundColor!!
                assertEquals(CarColor.TYPE_CUSTOM, color.type)
                assertEquals("$theme, $state", card, color.color)
            }
        }
        play("looking", "state" to "now", "nightVision" to true)
        assertEquals(CarTheme.nightVision.nowCard, map().backgroundColor!!.color)
    }

    @Test
    fun `one button is in the theme's colour, in cars that can show it`() {
        play("looking", "theme" to "forest", "state" to "clear")
        val main = map().actionStrip!!.actions.filter { it.flags and Action.FLAG_PRIMARY != 0 }
        assertEquals("Search", main.single().title.toString())
        assertEquals(CarTheme.FOREST.day.button, main.single().backgroundColor!!.color)
        play("looking", "state" to "now")
        assertEquals("Way out", map().actionStrip!!.actions.single { it.flags and Action.FLAG_PRIMARY != 0 }.title.toString())
        level(1)
        assertTrue(map().actionStrip!!.actions.all { it.flags == 0 })
        assertNull(map().mapActionStrip)
    }

    @Test
    fun `a warning on your road stands with the time of arrival`() {
        play("guiding", "state" to "now", "headline" to "Flood on your road")
        assertEquals("Flood on your road", map().destinationTravelEstimate!!.tripText.toString())
        play("guiding", "state" to "clear", "headline" to "Arrive 12:39 AM")
        assertNull(map().destinationTravelEstimate!!.tripText)
        assertTrue("the card says it", app.toastsShown.isEmpty())
    }

    @Test
    fun `an older car is told of a warning once`() {
        level(1)
        for (i in 1..3) play("guiding", "state" to "now", "headline" to "Flood on your road", "alert" to null)
        assertNull(map().destinationTravelEstimate!!.tripText)
        assertEquals(listOf("Flood on your road"), app.toastsShown.map { it.toString() })
    }

    /** As the car itself says it, which also stops taking turns from us. */
    @android.annotation.SuppressLint("RestrictedApi")
    private fun takeOver() {
        navigation.onStopNavigation()
        shadowOf(Looper.getMainLooper()).idle()
    }

    @Test
    fun `turns still on their way when another app takes over do no harm`() {
        Recording.play("guiding")
        takeOver()
        Recording.play("guiding")
    }

    @Test
    fun `another app that starts guiding leaves our trip waiting`() {
        Recording.play("guiding")
        takeOver()
        assertEquals("pause", asked.last().first)
        assertTrue(screens.top is TripScreen)
        val notice = notices().single()
        val opens = shadowOf(CarAppExtender(notice).contentIntent).savedIntent
        assertTrue("$opens", opens.toUri(0).contains("go-on") || opens.extras?.let { all -> all.keySet().any { "${all.get(it)}".contains("go-on") } } == true)
        assertEquals("Your trip is paused", CarAppExtender(notice).contentTitle.toString())
        assertTrue(CarAppExtender(notice).contentText.toString().contains("Fire Station 4"))
        assertNotEquals("no turns while another app guides", Notification.CATEGORY_NAVIGATION, notice.category)
        assertFalse("nobody ended it", asked.any { it.first == "end" })
    }

    @Test
    fun `a press on the notice goes on with the trip, and going back ends it`() {
        Recording.play("guiding")
        takeOver()
        Recording.play("planned")
        show()
        holdfast.onNewIntent(Intent(Intent.ACTION_VIEW, CarNotices.GO_ON))
        assertEquals("start", asked.last().first)
        assertTrue(screens.top is MapScreen)
        assertFalse(asked.any { it.first == "end" })

        Recording.play("guiding")
        assertEquals("the notice has done its work", Notification.CATEGORY_NAVIGATION, notices().single().category)
        takeOver()
        Recording.play("planned")
        show()
        car.onBackPressedDispatcher.onBackPressed()
        assertEquals("end", asked.last().first)
        assertEquals(1, notices().size)
        Recording.play("looking")
        assertTrue("nothing waits any more", notices().isEmpty())
    }

    @Test
    fun `the next turn stays in sight while something else has the screen`() {
        Recording.play("guiding")
        val notice = notices().single()
        assertEquals(Notification.CATEGORY_NAVIGATION, notice.category)
        assertEquals(CarLink.now!!.next!!.text, CarAppExtender(notice).contentTitle.toString())
        assertNotNull(CarAppExtender(notice).contentIntent)
        Recording.play("looking")
        assertTrue(notices().isEmpty())
    }

    private fun notices() =
        shadowOf(RuntimeEnvironment.getApplication().getSystemService(NotificationManager::class.java)).allNotifications

    @Test
    fun `builds every turn the phone can send`() {
        for (turn in TURNS) {
            Recording.play("guiding") { method, map ->
                if (method == "now") {
                    val step = mapOf("turn" to turn, "text" to "Do it", "meters" to 40.0)
                    map["next"] = step
                    map["then"] = step
                }
            }
            assertNotNull(turn, (map().navigationInfo as RoutingInfo).nextStep)
        }
    }

    @Test
    fun `shows arriving and finding a new way`() {
        Recording.play("guiding") { method, map -> if (method == "now") map["mode"] = "offRoute" }
        assertTrue((map().navigationInfo as RoutingInfo).isLoading)
        Recording.play("guiding") { method, map ->
            if (method == "now") {
                map["mode"] = "arrived"
                map["leftMeters"] = 0.0
                map["leftSeconds"] = 0
                map["next"] = null
            }
        }
        assertTrue(map().navigationInfo is MessageInfo)
        assertEquals(listOf("Done"), map().actionStrip!!.actions.map { it.title.toString() })
    }

    /** The phone's answers, by what is asked. */
    private fun answers(vararg by: Pair<String, Any?>) {
        val all = by.toMap()
        CarLink.ask = { what, arguments, done ->
            asked += what to arguments
            done(all[what])
        }
    }

    private fun place(id: String, icon: String, title: String = id) =
        mapOf("id" to id, "title" to title, "detail" to "2.1 km", "icon" to icon)

    /** What a page offers, whether or not the car shows it beside the map. */
    private fun content(): Template = template().let { if (it is MapWithContentTemplate) it.contentTemplate else it }

    private fun tiles() = (content() as GridTemplate).singleList!!.items.map { it as GridItem }

    private fun rows(): List<Row> = when (val page = content()) {
        is SearchTemplate -> page.itemList!!.items
        else -> (page as ListTemplate).singleList!!.items
    }.map { it as Row }

    private fun buttons() = (template() as MapWithContentTemplate).actionStrip!!.actions

    private fun tap(title: String) {
        val page = content()
        val delegate = if (page is GridTemplate) {
            tiles().first { it.title.toString() == title }.onClickDelegate
        } else {
            rows().first { it.title.toString() == title }.onClickDelegate
        }
        click(delegate!!)
        show()
    }

    private fun button(title: String) {
        click(buttons().first { it.title.toString() == title }.onClickDelegate!!)
        show()
    }

    @Test
    fun `places are one tap away, those not set yet can be`() {
        Recording.play("looking")
        answers("shortcuts" to listOf(place("work", "work", "Work"), place("s", "other", "Sam's house"), place("g", "fuel")))
        press("Places")
        show()
        assertEquals(listOf("Nearest", "Set home", "Work", "Sam's house", "g"), tiles().map { it.title.toString() })
        assertEquals(listOf("Search", "Colours"), buttons().map { it.title.toString() })
        tap("Sam's house")
        assertEquals("plan" to "s", asked.last { it.first == "plan" })
        assertTrue(screens.top is TripScreen)
    }

    /** The phone keeps what is picked, and says so with the next position. */
    private fun phoneKeepsLooks(vararg change: Pair<String, Any?>) {
        var kept = change.toMap()
        lateinit var now: Map<Any?, Any?>
        Recording.play("looking") { method, map ->
            if (method == "now") {
                map += kept
                now = map
            }
        }
        CarLink.ask = { what, arguments, done ->
            asked += what to arguments
            if (what == "theme" || what == "light") kept = kept + (what to arguments)
            done(null)
            CarLink.receive("now", now + kept)
        }
    }

    /** What a press on [title] would do, and whether only a parked car lets it. */
    private fun parkedOnly(title: String) = tiles().first { it.title.toString() == title }.onClickDelegate!!.isParkedOnly

    private fun picture(title: String) = tiles().first { it.title.toString() == title }.image!!

    private val themes = listOf("Sunny", "Gold", "Slate", "Sand", "Graphite", "Forest", "Sunset", "Copper", "Road")

    /** The button that has the theme's colour. */
    private fun marked() = buttons().single { it.flags and Action.FLAG_PRIMARY != 0 }.title.toString()

    @Test
    fun `the colours are picked in the car, and show at once`() {
        phoneKeepsLooks()
        press("Places")
        show()
        button("Colours")
        assertTrue(screens.top is LookScreen)
        val seen = mutableListOf<String>()
        // As many pages as this car needs for all of them.
        while (true) {
            val here = tiles().map { it.title.toString() }
            seen += here - "More"
            if ("More" !in here) break
            tap("More")
        }
        assertEquals(themes, seen)
        assertTrue("comparing pictures is for a parked car", parkedOnly("Road"))
        val before = tiles().map { it.title.toString() }
        val (unpicked, other) = picture("Road") to picture("Copper")
        tap("Road")
        assertEquals("theme" to "road", asked.last())
        assertTrue("you can try another", screens.top is LookScreen)
        assertEquals(CarTheme.ROAD.day, CarTheme.now(dark = false))
        assertEquals("a car closes an app that shows too many pages, and new titles make a new page", before, tiles().map { it.title.toString() })
        assertTrue("the tick is on it now", unpicked !== picture("Road"))
        assertTrue("and the others are as they were", other === picture("Copper"))
    }

    @Test
    fun `light or dark is one press on the road too`() {
        phoneKeepsLooks()
        press("Places")
        show()
        button("Colours")
        assertEquals(listOf("With the car", "Light", "Dark"), buttons().map { it.title.toString() })
        assertEquals("With the car", marked())
        assertFalse(buttons().any { it.onClickDelegate!!.isParkedOnly })
        button("Dark")
        assertEquals("light" to "dark", asked.last())
        assertEquals("Dark", marked())
        for (dark in listOf(true, false)) assertEquals(CarTheme.SUNNY.dusk, CarTheme.now(dark))
        assertEquals("the car's own buttons stay with the car", CarTheme.SUNNY.day, CarTheme.withCar(dark = false))
        button("Light")
        for (dark in listOf(true, false)) assertEquals(CarTheme.SUNNY.day, CarTheme.now(dark))
        button("With the car")
        assertEquals(CarTheme.SUNNY.dusk, CarTheme.now(dark = true))
        assertEquals(CarTheme.SUNNY.day, CarTheme.now(dark = false))
    }

    @Test
    fun `night vision has its own colours, and says so`() {
        phoneKeepsLooks("nightVision" to true, "light" to "light")
        assertEquals("it wins over all of it", CarTheme.nightVision, CarTheme.now(dark = false))
        press("Places")
        show()
        button("Colours")
        assertTrue(tiles().isEmpty())
        assertTrue((content() as GridTemplate).singleList!!.noItemsMessage.toString().startsWith("Night vision is on"))
    }

    @Test
    fun `an older car has all the colours on two pages`() {
        car.updateHandshakeInfo(androidx.car.app.HandshakeInfo("test", 6))
        phoneKeepsLooks("light" to "dark")
        press("Places")
        show()
        tap("Colours")
        val first = tiles().map { it.title.toString() }
        assertEquals("More", first.last())
        tap("More")
        val all = first.dropLast(1) + tiles().map { it.title.toString() }
        assertEquals("a third page would be the fifth, which can't be a list", themes + listOf("With the car", "Light"), all)
        tap("Light")
        assertEquals("light" to "light", asked.last())
        assertTrue("back to the map, to see it", template() is NavigationTemplate)
    }

    @Test
    fun `the nearest place is driven to at once`() {
        Recording.play("looking")
        answers("places" to listOf(place("n1", "medical", "Bluewater Health")))
        press("Places")
        show()
        tap("Nearest")
        assertEquals("Bluewater Health", rows().single().title.toString())
        click(rows().single().onClickDelegate!!)
        assertEquals("go" to "n1", asked.last())
        assertTrue(template() is NavigationTemplate)
    }

    @Test
    fun `search looks as you type, and further once you are done`() {
        Recording.play("looking")
        answers("search" to listOf(place("a", "address", "12 Main Street")))
        press("Search")
        show()
        val callback = (template() as SearchTemplate).searchCallbackDelegate
        callback.sendSearchTextChanged("12", object : OnDoneCallback {})
        callback.sendSearchTextChanged("12 M", object : OnDoneCallback {})
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(1))
        fun looked() = asked.filter { it.first == "search" }.map { it.second }
        assertEquals("the first is what was last typed", mapOf("words" to "12 M", "finished" to false), looked().last())
        assertEquals(2, looked().size)
        callback.sendSearchSubmitted("12 Main Street", object : OnDoneCallback {})
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(mapOf("words" to "12 Main Street", "finished" to true), looked().last())
        tap("12 Main Street")
        assertEquals("plan" to "a", asked.last { it.first == "plan" })
    }

    @Test
    fun `a recent trip is removed after a yes, and the search is asked again`() {
        Recording.play("looking")
        val library = place("recent:1", "recent", "Library")
        answers("search" to listOf(library, place("home", "home", "Home")), "recent" to listOf(library))
        press("Search")
        show()
        assertEquals(listOf("Library", "Home"), rows().map { it.title.toString() })
        val edit = (template() as SearchTemplate).actionStrip!!.actions.single()
        assertEquals("Edit recent", edit.title.toString())
        click(edit.onClickDelegate!!)
        show()
        fun answer(title: String) {
            tap("Library")
            show()
            val question = template() as MessageTemplate
            assertTrue(question.message.toString().contains("Library"))
            click(question.actions.first { it.title.toString() == title }.onClickDelegate!!)
            show()
        }
        answer("Keep")
        assertTrue(asked("forget").isEmpty())
        answers("recent" to emptyList<Any>())
        answer("Remove")
        assertEquals("recent:1", asked("forget").single())
        assertTrue("the list was read again", rows().isEmpty())
        val before = asked("search").size
        answers("search" to listOf(place("home", "home", "Home")))
        screens.pop()
        show()
        assertEquals(before + 1, asked("search").size)
        assertNull("nothing is left to edit", (template() as SearchTemplate).actionStrip)
    }

    @Test
    fun `an answer to older words is not shown`() {
        Recording.play("looking")
        val waiting = mutableListOf<(Any?) -> Unit>()
        CarLink.ask = { _, _, done -> waiting += done }
        press("Search")
        show()
        val callback = (template() as SearchTemplate).searchCallbackDelegate
        callback.sendSearchSubmitted("Second", object : OnDoneCallback {})
        shadowOf(Looper.getMainLooper()).idle()
        waiting[1](listOf(place("2", "address")))
        waiting[0](listOf(place("1", "address")))
        assertEquals("2", rows().single().title.toString())
    }

    @Test
    fun `home is set from the car`() {
        Recording.play("looking")
        answers("search" to listOf(place("a", "address", "12 Main Street")))
        press("Places")
        show()
        tap("Set home")
        tap("12 Main Street")
        assertEquals("saveAs" to mapOf("kind" to "home", "id" to "a"), asked.last())
        assertEquals("12 Main Street is now your home.", app.toastsShown.last().toString())
        assertTrue(template() is NavigationTemplate)
    }

    /** Opens the trip in the recording of one with a stop, before it starts. */
    private fun planned(parking: Any? = null) {
        answers("search" to listOf(place("p", "grocery", "Market")), "shortcuts" to listOf(place("s", "other", "Sam's house")))
        // The phone has it worked out by the time it answers.
        Recording.play("planned") { method, map -> if (method == "trip") map["parking"] = parking }
        press("Places")
        show()
        tap("Sam's house")
    }

    @Test
    fun `a trip is looked at before it starts`() {
        planned()
        assertEquals(listOf("Market", "Fire Station 4"), rows().map { it.title.toString() })
        assertTrue(rows().first().texts.single().toString().startsWith("Arrive "))
        assertEquals(listOf("Go", "Add stop", "Voice"), buttons().map { it.title.toString() })
        button("Go")
        assertEquals("start", asked.last().first)
        assertTrue(template() is NavigationTemplate)
        assertFalse("it was started, not dropped", asked.any { it.first == "end" })
    }

    @Test
    fun `where to park is picked before it starts`() {
        fun choice(title: String, detail: String, picked: Boolean) = mapOf("title" to title, "detail" to detail, "picked" to picked)
        val parking = mapOf(
            "title" to "Choose parking",
            "detail" to "The closest is 120 m from the door",
            "choices" to listOf(choice("At the door", "No walk", true), choice("Green P", "120 m on foot, paid", false)),
        )
        planned(parking)
        tap("Choose parking")
        assertEquals(listOf("At the door", "Green P"), rows().map { it.title.toString() })
        assertEquals("Picked. No walk", rows().first().texts.single().toString())
        tap("Green P")
        assertEquals("park" to 1, asked.last())
        assertTrue("back to the trip", screens.top is TripScreen)
    }

    @Test
    fun `a trip that was only looked at is dropped`() {
        planned()
        screens.pop()
        assertEquals("end", asked.last().first)
    }

    @Test
    fun `stops are added, put first and left out`() {
        planned()
        button("Add stop")
        tap("Market")
        assertEquals("addStop" to "p", asked.last())
        assertTrue(screens.top is TripScreen)
        tap("Fire Station 4")
        assertEquals(listOf("Go here first", "Leave it out"), rows().map { it.title.toString() })
        tap("Go here first")
        assertEquals("goFirstTo" to 1, asked.last())
        tap("Market")
        assertEquals("the first is first already", listOf("Leave it out"), rows().map { it.title.toString() })
        tap("Leave it out")
        assertEquals("dropPlace" to 0, asked.last())
    }

    @Test
    fun `a trip under way is changed without ending it`() {
        Recording.play("guiding")
        press("Trip")
        show()
        assertEquals(listOf("Add stop", "Voice", "Colours"), buttons().map { it.title.toString() })
        button("Voice")
        assertEquals("sound" to null, asked.last())
        screens.pop()
        assertFalse(asked.any { it.first == "end" })
    }

    @Test
    fun `an older car gets the same choices on pages of their own`() {
        for (level in listOf(1, 5)) {
            level(level)
            planned()
            assertTrue(template() is ListTemplate)
            assertEquals(
                listOf("Go", "Add stop", "Voice", "Market", "Fire Station 4"),
                rows().map { it.title.toString() },
            )
            tap("Market")
            screens.popToRoot()
            press("Places")
            show()
            assertEquals("Search", tiles().first().title.toString())
            tap("Search")
            assertTrue(template() is SearchTemplate)
            screens.popToRoot()
        }
    }

    @Test
    fun `a way round what is on the road is offered with the time that is left`() {
        fun offer(left: Long?) = Recording.play("guiding") { method, map ->
            if (method == "now") {
                map["detour"] = mapOf(
                    "id" to "tree",
                    "title" to "Road blocked ahead",
                    "meters" to 800.0,
                    "cost" to "Going around takes 3 minutes longer.",
                    "left" to left,
                )
            }
        }
        offer(9000)
        val detour = CarLink.now!!.detour!!
        val alert = (screens.top as MapScreen).detourAlert(detour)
        assertTrue(alert.title.toString().startsWith("Road blocked ahead, "))
        assertEquals("Going around takes 3 minutes longer.", alert.subtitle.toString())
        assertEquals(9000L, alert.durationMillis)
        assertEquals(listOf("Go around", "Stay on"), alert.actions.map { it.title.toString() })
        click(alert.actions[0].onClickDelegate!!)
        click(alert.actions[1].onClickDelegate!!)
        assertEquals(listOf(true, false), asked("detour"))

        // One that waits to be wanted is up for as long as any question.
        offer(null)
        assertTrue((screens.top as MapScreen).detourAlert(CarLink.now!!.detour!!).durationMillis >= 9000)
        Recording.play("guiding")
        assertNull(CarLink.now!!.detour)
    }

    @Test
    fun `a trip to a closed place is asked about first`() {
        Recording.play("looking") { method, map ->
            if (method == "now") {
                map["closing"] = mapOf(
                    "id" to 7,
                    "title" to "Bean There will be closed",
                    "detail" to "You get there at 9:40 PM. It opens tomorrow at 8:00 AM.",
                    "underWay" to false,
                    "left" to 9000,
                )
            }
        }
        // A car only shows an alert over a map.
        assertTrue(template() is NavigationTemplate)
        val question = CarLink.now!!.closing!!
        val alert = (screens.top as MapScreen).closedAlert(question)
        assertEquals("Bean There will be closed", alert.title.toString())
        assertEquals(9000L, alert.durationMillis)
        assertEquals(listOf("Continue", "Cancel"), alert.actions.map { it.title.toString() })
        click(alert.actions[0].onClickDelegate!!)
        click(alert.actions[1].onClickDelegate!!)
        assertEquals(listOf(true, false), asked("closing"))
        val underWay = (screens.top as MapScreen).closedAlert(question.copy(underWay = true))
        assertEquals("End trip", underWay.actions[1].title.toString())
        Recording.play("looking")
        assertNull(CarLink.now!!.closing)
    }

    @Test
    fun `a report is two taps, and one more to take it back`() {
        Recording.play("guiding")
        answers("reportKinds" to listOf(place("crash", "crash", "Crash"), place("volcano", "nobody drew this", "New")))
        press("Report")
        show()
        assertEquals(listOf("Crash", "New"), tiles().map { it.title.toString() })
        tap("Crash")
        assertEquals("report" to "crash", asked.last())
        assertTrue(template() is NavigationTemplate)
        val alert = (screens.top as MapScreen).reported("Crash")
        assertEquals("Crash is on the map", alert.title.toString())
        click(alert.actions.first { it.title.toString() == "Take it back" }.onClickDelegate!!)
        assertEquals("takeBack", asked.last().first)
    }

    @Test
    fun `a sign that the map lacks is added from the Report page`() {
        val what = "Traffic light added at Chuo-dori and Edo-dori"
        val whoSees = "Others get it once a second person adds it."
        Recording.play("guiding")
        answers(
            "reportKinds" to listOf(place("crash", "crash", "Crash")),
            "missingSigns" to listOf(place("light", "light", "Traffic light"), place("stop", "stop", "Stop sign")),
            "addSign" to mapOf("what" to what, "whoSees" to whoSees),
        )
        press("Report")
        show()
        assertEquals(listOf("Crash", "Traffic light", "Stop sign"), tiles().map { it.title.toString() })
        tap("Traffic light")
        assertEquals("addSign" to "light", asked.last())
        assertTrue(template() is NavigationTemplate)
        val alert = (screens.top as MapScreen).added(what, whoSees)
        assertEquals(what, alert.title.toString())
        assertEquals(whoSees, alert.subtitle.toString())
        click(alert.actions.first { it.title.toString() == "Take it back" }.onClickDelegate!!)
        assertEquals("takeBack", asked.last().first)

        answers("addSign" to "No junction close enough to be sure.")
        (screens.top as MapScreen).addSign("stop")
        assertTrue(app.toastsShown.last().toString().contains("No junction"))
    }

    @Test
    fun `when it could be more than one junction, the car asks which`() {
        Recording.play("looking")
        val added = "Stop sign added at Chuo-dori and Edo-dori"
        answers(
            "reportKinds" to listOf(place("crash", "crash", "Crash")),
            "missingSigns" to listOf(place("stop", "stop", "Stop sign")),
            "addSign" to mapOf(
                "which" to listOf(
                    mapOf("id" to "0", "title" to "Chuo-dori and Edo-dori", "detail" to "80 m ahead", "icon" to "address"),
                    mapOf("id" to "1", "title" to "Chuo-dori and Kaji-dori", "detail" to "300 m ahead", "icon" to "address"),
                ),
            ),
            "addSignAt" to mapOf("what" to added),
        )
        press("Report")
        show()
        tap("Stop sign")
        show()
        assertTrue(screens.top is WhichJunctionScreen)
        tap("Chuo-dori and Kaji-dori")
        assertEquals("addSignAt" to "1", asked.last())
        assertTrue(screens.top is MapScreen)
    }

    @Test
    fun `the two signs are in sight, and push no hazard off the page`() {
        Recording.play("guiding")
        val many = (1..9).map { place("k$it", "crash", "Kind $it") }
        val signs = listOf(place("light", "light", "Traffic light"), place("stop", "stop", "Stop sign"))
        answers("reportKinds" to many, "missingSigns" to signs)
        press("Report")
        show()
        val room = (screens.top as ReportScreen).carContext.room(ConstraintManager.CONTENT_LIMIT_TYPE_GRID)
        val titles = tiles().map { it.title.toString() }
        if (room >= 11) {
            assertEquals(listOf("Kind 6", "Traffic light", "Stop sign", "Kind 7"), titles.subList(5, 9))
        } else {
            assertEquals(many.take(room).map { "Kind ${it["id"].toString().drop(1)}" }, titles)
            val strip = (template() as MapWithContentTemplate).actionStrip!!
            click(strip.actions.single { it.title.toString() == "Light or stop sign" }.onClickDelegate!!)
            show()
            assertEquals(listOf("Traffic light", "Stop sign"), tiles().map { it.title.toString() })
        }
    }

    @Test
    fun `without signs to add there are none, and an older car keeps its kinds`() {
        Recording.play("guiding")
        answers("reportKinds" to listOf(place("crash", "crash", "Crash")), "missingSigns" to emptyList<Any>())
        press("Report")
        show()
        assertNull((template() as MapWithContentTemplate).actionStrip)
        level(1)
        val kinds = (1..5).map { place("k$it", "crash", "Kind $it") }
        for ((some, shown) in listOf(kinds to 5, kinds.take(4) to 6)) {
            answers("reportKinds" to some, "missingSigns" to listOf(place("light", "light", "Traffic light"), place("stop", "stop", "Stop sign")))
            screens.popToRoot()
            press("Report")
            show()
            assertEquals(shown, tiles().size)
            assertEquals(shown == 6, tiles().any { it.title.toString() == "Stop sign" })
        }
    }

    @Test
    fun `an older car says how to take a report back`() {
        level(1)
        Recording.play("looking")
        answers("reportKinds" to listOf(place("crash", "crash", "Crash")))
        press("Report")
        show()
        tap("Crash")
        assertTrue(app.toastsShown.last().toString().contains("press Report"))

        // Without buttons beside the map, it stands first among the kinds.
        answers("reportKinds" to listOf(place("crash", "crash", "Crash")), "yourReports" to listOf(place("r1", "crash", "Crash")))
        press("Report")
        show()
        assertEquals(listOf("Take one back", "Crash"), tiles().map { it.title.toString() })
        tap("Take one back")
        show()
        tap("Crash")
        assertEquals("takeBack" to "r1", asked.last())
    }

    @Test
    fun `a report can be taken back long after, from the Report page`() {
        Recording.play("guiding")
        answers(
            "reportKinds" to listOf(place("crash", "crash", "Crash")),
            "yourReports" to listOf(place("r1", "police", "Police activity"), place("r2", "crash", "Crash")),
            "takeBack" to null,
        )
        press("Report")
        show()
        val strip = (template() as MapWithContentTemplate).actionStrip!!
        click(strip.actions.single { it.title.toString() == "Take one back" }.onClickDelegate!!)
        show()
        tap("Crash")
        assertEquals("takeBack" to "r2", asked.last())
        assertTrue(template() is NavigationTemplate)
        assertTrue(app.toastsShown.last().toString().contains("Taken back"))

        // Too late: somebody else has seen it by now.
        answers("takeBack" to "That one can no longer be taken back.")
        (screens.top as MapScreen).takeBack("r1")
        assertTrue(app.toastsShown.last().toString().contains("no longer"))
    }

    @Test
    fun `with nothing of yours on the map there is nothing to take back`() {
        Recording.play("guiding")
        answers("reportKinds" to listOf(place("crash", "crash", "Crash")), "yourReports" to emptyList<Any>())
        press("Report")
        show()
        assertNull((template() as MapWithContentTemplate).actionStrip)
    }

    @Test
    fun `a press on your own mark asks before it takes it back`() {
        Recording.play("guiding")
        val alert = (screens.top as MapScreen).takeBackAlert(CarMap.Mine("r2", "Crash", RectF()))
        assertEquals("Your report: Crash", alert.title.toString())
        click(alert.actions.single { it.title.toString() == "Keep it" }.onClickDelegate!!)
        assertTrue(asked("takeBack").isEmpty())
        click(alert.actions.single { it.title.toString() == "Take it back" }.onClickDelegate!!)
        assertEquals(listOf("r2"), asked("takeBack"))
    }

    @Test
    fun `a report that can't be placed is not said to be`() {
        Recording.play("looking")
        answers("reportKinds" to "Holdfast can't tell where you are.")
        press("Report")
        show()
        assertEquals("Holdfast can't tell where you are.", (content() as GridTemplate).singleList!!.noItemsMessage.toString())
    }

    @Test
    fun `counts minutes as the phone does`() {
        val shown = listOf(0L to 0L, 1L to 1L, 59L to 1L, 60L to 1L, 61L to 2L, 299L to 5L)
        for ((seconds, minutes) in shown) assertEquals("$seconds s", minutes, CarFormat.minutes(seconds))

        Recording.play("guiding") { method, map -> if (method == "now") map["leftSeconds"] = 61 }
        val left = map().destinationTravelEstimate!!
        assertEquals(120, left.remainingTimeSeconds)
        // The time of arrival is not rounded with it.
        assertEquals(CarLink.now!!.arrives, left.arrivalTimeAtDestination!!.timeSinceEpochMillis)
    }

    @Test
    fun `gives no distance to a hazard you are at`() {
        assertEquals("Flood ahead, 400 m", CarFormat.title(CarNow.Ahead("h", "Flood ahead", 402.0)))
        assertEquals("Flood here", CarFormat.title(CarNow.Ahead("h", "Flood here", 3.0)))
    }

    @Test
    fun `asks about what a driver can tell, not about an official fire`() {
        fun asks(alert: Map<String, Any>): Boolean {
            Recording.play("guiding") { method, map -> if (method == "now") map["alert"] = alert }
            return CarLink.now!!.alert!!.asks
        }
        val ahead = mapOf("id" to "h", "title" to "Fire ahead", "meters" to 400.0)
        assertTrue(asks(ahead))
        assertTrue(!asks(ahead + ("asks" to false)))
    }

    @Test
    fun `says why there are no places to list`() {
        Recording.play("looking")
        answer = "Holdfast can't tell where you are."
        press("Places")
        show()
        tap("Nearest")
        assertEquals(answer, (content() as ListTemplate).singleList!!.noItemsMessage.toString())
    }

    @Test
    fun `says why when the phone can't`() {
        Recording.play("looking")
        answer = "Nowhere on this map stays clear for six hours. Get indoors."
        press("Way out")
        assertEquals(answer, app.toastsShown.last().toString())
    }

    private companion object {
        /** Every value of `Turn` in lib/routing/router.dart. */
        val TURNS = listOf(
            "start", "straight", "slightLeft", "left", "sharpLeft", "slightRight", "right", "sharpRight", "uTurn", "arrive",
        )
    }

    @Test
    fun `shows the lanes before a turn, and which arrow to follow`() {
        Recording.play("guiding")
        assertTrue((map().navigationInfo as RoutingInfo).currentStep!!.lanes.isEmpty())
        // Left; straight on; straight on or right.
        play("guiding", "lanes" to listOf(2, 2, 8, 0, 8 or 32, 0))
        val step = (map().navigationInfo as RoutingInfo).currentStep!!
        assertEquals(3, step.lanes.size)
        assertNotNull(step.lanesImage)
        val arrows = step.lanes.map { lane -> lane.directions.map { it.shape to it.isRecommended } }
        assertEquals(
            listOf(
                listOf(LaneDirection.SHAPE_NORMAL_LEFT to true),
                listOf(LaneDirection.SHAPE_STRAIGHT to false),
                listOf(LaneDirection.SHAPE_STRAIGHT to false, LaneDirection.SHAPE_NORMAL_RIGHT to false),
            ),
            arrows,
        )
    }
}
