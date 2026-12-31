package dev.holdfast.holdfast.car

import androidx.activity.OnBackPressedCallback
import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Template
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner

/**
 * Where the trip goes: before you set off, with the whole way on the map, and
 * on the road, to add a stop or leave one out.
 *
 * [paused]: another app guides for now. The trip stays when this page goes
 * together with the car, and ends only when somebody goes back from it.
 */
class TripScreen(carContext: CarContext, private val main: MapScreen, private val paused: Boolean = false) : Screen(carContext) {
    /** The phone is working something out. */
    private var busy = false
    private var started = false
    private var shown: Any? = null

    private val listener = CarLink.Listener { what ->
        if (what == "detached" || what == "attached") return@Listener screenManager.popToRoot()
        if (what != "trip" && what != "now") return@Listener
        val content = content()
        if (content == shown) return@Listener
        shown = content
        invalidate()
    }

    init {
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onCreate(owner: LifecycleOwner) {
                CarLink.listen(listener)
                if (paused) carContext.onBackPressedDispatcher.addCallback(owner, back)
            }

            override fun onStart(owner: LifecycleOwner) {
                main.map.overview = true
            }

            override fun onStop(owner: LifecycleOwner) {
                main.map.overview = false
            }

            override fun onDestroy(owner: LifecycleOwner) {
                CarLink.unlisten(listener)
                // Only looked at: the phone needn't keep showing it either.
                if (!paused && !started && !driving()) CarLink.ask("end", null) {}
            }
        })
    }

    private val back by lazy {
        object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                if (!driving()) CarLink.ask("end", null) {}
                screenManager.pop()
            }
        }
    }

    private fun driving() = CarLink.now?.mode.let { it == CarNow.Mode.GUIDING || it == CarNow.Mode.OFF_ROUTE }

    private fun content(): Any = listOf(busy, driving(), CarLink.trip)

    override fun onGetTemplate(): Template {
        shown = content()
        val trip = CarLink.trip
        val driving = driving()
        val panel = CarPanel(
            when {
                trip == null -> "Your trip"
                trip.places.size == 1 -> trip.places.single().title
                else -> "${trip.places.size} places, ${trip.distance}"
            },
        )
        if (busy || trip == null) {
            panel.loading = busy
            panel.none = "No trip."
            return panel.build(this, main.map)
        }
        val signs = CarIcons.Signs(CarTheme.now(carContext.isDarkMode))
        trip.places.forEachIndexed { i, place ->
            val last = i == trip.places.lastIndex
            panel.add(
                CarPanel.Item(
                    place.title,
                    place.detail,
                    if (last) signs.sign("end") else signs.number(i + 1),
                    opens = trip.places.size > 1,
                    // A trip to one place has nothing to change about it.
                    press = if (trip.places.size > 1) ({ screenManager.push(StopScreen(carContext, main, i, place.title)) }) else null,
                ),
            )
        }
        trip.parking?.takeIf { !driving }?.let {
            panel.add(
                CarPanel.Item(it.title, it.detail, signs.sign("parking"), opens = true) {
                    screenManager.push(ParkingScreen(carContext, main))
                },
            )
        }
        if (!driving) panel.button("Go", "go", first = true, press = ::go)
        panel.button("Add stop", "add", first = driving) {
            screenManager.push(SearchScreen(carContext, main, SearchScreen.For.STOPPING))
        }
        if (trip.places.size > 2) panel.button("Best order", "order") { change("quickestOrder", null) }
        // It says how it is now, and a press goes on to the next way.
        panel.button(trip.sound.title, trip.sound.name.lowercase()) { CarLink.ask("sound", null) {} }
        // The sun gets low on the road too. Where there are more buttons than fit, this one goes.
        if (driving && CarPanel.beside(carContext)) {
            panel.button("Colours", "palette") { screenManager.push(LookScreen(carContext, main)) }
        }
        return panel.build(this, main.map)
    }

    private fun go() {
        started = true
        screenManager.popToRoot()
        main.request("start")
    }

    private fun change(what: String, arguments: Any?) {
        if (busy) return
        busy = true
        invalidate()
        tell(what, arguments) {
            busy = false
            invalidate()
        }
    }

    companion object {
        /** Works out the way to the place [id] and shows it, from any screen. */
        fun plan(from: Screen, main: MapScreen, id: String) {
            from.screenManager.popToRoot()
            main.working("plan", id) {
                main.screenManager.push(TripScreen(from.carContext, main))
            }
        }
    }
}

/** Where to leave the car: at the door, or the parking around it, the shortest walk first. */
class ParkingScreen(carContext: CarContext, private val main: MapScreen) : Screen(carContext) {
    override fun onGetTemplate(): Template {
        val signs = CarIcons.Signs(CarTheme.now(carContext.isDarkMode))
        val panel = CarPanel("Where to park")
        val choices = CarLink.trip?.parking?.choices.orEmpty()
        panel.none = "No parking known around there."
        choices.forEachIndexed { i, choice ->
            panel.add(
                CarPanel.Item(
                    choice.title,
                    if (choice.picked) "Picked. ${choice.detail}" else choice.detail,
                    signs.sign(if (i == 0) "end" else "parking"),
                    press = {
                        tell("park", i)
                        screenManager.pop()
                    },
                ),
            )
        }
        return panel.build(this, main.map)
    }
}

/** What can be done with one place of a trip: a car's list can't be dragged. */
class StopScreen(carContext: CarContext, private val main: MapScreen, private val index: Int, private val name: String) :
    Screen(carContext) {
    override fun onGetTemplate(): Template {
        val signs = CarIcons.Signs(CarTheme.now(carContext.isDarkMode))
        fun press(what: String): () -> Unit = {
            // The trip may have moved on since: a stop you have been at is gone.
            if (CarLink.trip?.places?.getOrNull(index)?.title == name) tell(what, index)
            screenManager.pop()
        }
        val panel = CarPanel(name)
        if (index > 0) panel.add(CarPanel.Item("Go here first", "Before the other stops", signs.sign("up"), press = press("goFirstTo")))
        panel.add(CarPanel.Item("Leave it out", "The rest stays as it is", signs.quiet("bin"), press = press("dropPlace")))
        return panel.build(this, main.map)
    }
}
