package dev.holdfast.holdfast.car

import android.Manifest
import android.content.Intent
import android.os.Looper
import androidx.car.app.AppManager
import androidx.car.app.ScreenManager
import androidx.car.app.model.Action
import androidx.car.app.model.CarColor
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.MessageTemplate
import androidx.car.app.model.OnClickDelegate
import androidx.car.app.model.Row
import androidx.car.app.model.Template
import androidx.car.app.navigation.NavigationManager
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
    private lateinit var session: SessionController

    @Before
    fun connect() {
        shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION)
        car.fakeHost // The host is there; the level is what a current car has.
        car.updateHandshakeInfo(androidx.car.app.HandshakeInfo("test", 7))
        CarLink.ask = { what, arguments, done ->
            asked += what to arguments
            done(answer)
        }
        session = SessionController(HoldfastSession(), car, Intent()).moveToState(Lifecycle.State.RESUMED)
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
        assertTrue(stuck.message.toString().contains("open it on your phone"))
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
        assertEquals(listOf("Way out", "Places"), map().actionStrip!!.actions.map { it.title.toString() })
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

        press("End")
        assertEquals("end", asked.last().first)
        Recording.play("looking")
        assertEquals(1, navigation.navigationEndedCount)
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
        play("looking", "theme" to "forest")
        val main = map().actionStrip!!.actions.filter { it.flags and Action.FLAG_PRIMARY != 0 }
        assertEquals("Way out", main.single().title.toString())
        assertEquals(CarTheme.FOREST.day.button, main.single().backgroundColor!!.color)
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

    @Test
    fun `another app that starts guiding ends our trip`() {
        Recording.play("guiding")
        navigation.navigationManagerCallback!!.onStopNavigation()
        assertEquals("end", asked.last().first)
    }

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

    @Test
    fun `lists places and drives to the one you pick`() {
        Recording.play("looking")
        answer = listOf(mapOf("id" to "n1", "title" to "Bluewater Health", "detail" to "Medical, 2.1 km north, stays clear"))
        press("Places")
        show()
        val list = template() as ListTemplate
        val row = list.singleList!!.items.single() as Row
        assertEquals("Bluewater Health", row.title.toString())
        answer = null
        click(row.onClickDelegate!!)
        assertEquals("go" to "n1", asked.last())
        assertTrue(template() is NavigationTemplate)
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
        assertEquals(answer, (template() as ListTemplate).singleList!!.noItemsMessage.toString())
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
}
