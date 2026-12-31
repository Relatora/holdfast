package dev.holdfast.holdfast.car

import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Template

/** Home, work, the places you saved and those you starred, one tap from the map. */
class PlacesScreen(carContext: CarContext, private val main: MapScreen) : Screen(carContext) {
    private var places: List<CarPlace>? = null

    init {
        CarLink.ask("shortcuts", null) { answer ->
            places = CarPlace.list(answer)
            invalidate()
        }
    }

    override fun onGetTemplate(): Template {
        val panel = CarPanel("Places", grid = true)
        panel.button("Search", "search", first = true) { search(SearchScreen.For.GOING) }
        val colours = { screenManager.push(LookScreen(carContext, main)) }
        if (CarPanel.beside(carContext)) panel.button("Colours", "palette", press = colours)
        val places = places ?: return panel.apply { loading = true }.build(this, main.map)
        val signs = CarIcons.Signs(CarTheme.now(carContext.isDarkMode))
        fun tile(place: CarPlace) = panel.add(
            CarPanel.Item(place.title, place.detail, signs.sign(place.icon)) { TripScreen.plan(this, main, place.id) },
        )
        // What to reach when something is wrong comes before where you live.
        panel.add(
            CarPanel.Item("Nearest", "Water, food, help", signs.sign("nearest")) {
                screenManager.push(NearestScreen(carContext, main))
            },
        )
        val home = places.firstOrNull { it.icon == "home" }
        val work = places.firstOrNull { it.icon == "work" }
        if (home != null) tile(home) else panel.add(
            CarPanel.Item("Set home", icon = signs.quiet("home")) { search(SearchScreen.For.HOME) },
        )
        if (work != null) tile(work) else panel.add(
            CarPanel.Item("Set work", icon = signs.quiet("work")) { search(SearchScreen.For.WORK) },
        )
        places.filter { it !== home && it !== work }.forEach(::tile)
        // After your places, which may take all the room that an older car has.
        if (!CarPanel.beside(carContext)) panel.add(CarPanel.Item("Colours", icon = signs.quiet("palette"), press = colours))
        return panel.build(this, main.map)
    }

    private fun search(purpose: SearchScreen.For) = screenManager.push(SearchScreen(carContext, main, purpose))
}

/** The nearest place of each kind that you can still reach, best first. */
class NearestScreen(carContext: CarContext, private val main: MapScreen) : Screen(carContext) {
    private var places: List<CarPlace>? = null
    private var none = "Nowhere on your map is clear and near enough. Get indoors."

    init {
        CarLink.ask("places", null) { answer ->
            if (answer is String) none = answer // Why there is no telling.
            places = CarPlace.list(answer)
            invalidate()
        }
    }

    override fun onGetTemplate(): Template {
        val panel = CarPanel("Nearest you can reach")
        val places = places ?: return panel.apply { loading = true }.build(this, main.map)
        panel.none = none
        val signs = CarIcons.Signs(CarTheme.now(carContext.isDarkMode))
        for (place in places) {
            panel.add(
                CarPanel.Item(place.title, place.detail, signs.sign(place.icon)) {
                    // In a hurry nobody wants to look at the way first.
                    screenManager.popToRoot()
                    main.request("go", place.id)
                },
            )
        }
        return panel.build(this, main.map)
    }
}
