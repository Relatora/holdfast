package dev.holdfast.holdfast.car

import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.constraints.ConstraintManager
import androidx.car.app.model.Template
import androidx.car.app.versioning.CarAppApiLevels

/**
 * What did you see? One tap, and it is on the map where you were when this
 * page opened. The kinds stand in the driver's own order. What you reported
 * earlier can be taken back from here.
 */
class ReportScreen(carContext: CarContext, private val main: MapScreen) : Screen(carContext) {
    private var kinds: List<CarPlace>? = null
    private var yours = emptyList<CarPlace>()
    private var missing = emptyList<CarPlace>()
    private var none = "Nothing to report from here."
    private val pictures = ReportPictures(carContext)

    init {
        CarLink.ask("reportKinds", null) { answer ->
            if (answer is String) none = answer
            // Together, as a car counts how often a page changes.
            CarLink.ask("yourReports", null) { reports ->
                CarLink.ask("missingSigns", null) { signs ->
                    yours = CarPlace.list(reports)
                    missing = CarPlace.list(signs)
                    kinds = CarPlace.list(answer)
                    invalidate()
                }
            }
        }
    }

    override fun onGetTemplate(): Template {
        val panel = CarPanel("What do you see?", grid = true)
        val kinds = kinds ?: return panel.apply { loading = true }.build(this, main.map)
        panel.none = none
        if (yours.isNotEmpty()) {
            panel.button("Take one back", "bin") { screenManager.push(TakeBackScreen(carContext, main, yours)) }
        }
        val colors = CarTheme.now(carContext.isDarkMode)
        val hazards = kinds.map { kind ->
            CarPanel.Item(kind.title, icon = pictures.of(kind.icon, colors)) {
                screenManager.popToRoot()
                main.report(kind.id, kind.title)
            }
        }
        val signs = missing.map { sign ->
            CarPanel.Item(sign.title, icon = pictures.of(sign.icon, colors)) {
                screenManager.popToRoot()
                main.addSign(sign.id)
            }
        }
        // A light that the map lacks is no danger, so what is comes first; but
        // in sight, as nobody looks for it anywhere else. In a car with little
        // room it must not push a hazard off the page.
        val older = carContext.carAppApiLevel < CarAppApiLevels.LEVEL_7
        val room = carContext.room(ConstraintManager.CONTENT_LIMIT_TYPE_GRID) - if (older && yours.isNotEmpty()) 1 else 0
        val fits = hazards.size + signs.size <= room
        for (item in hazards.take(IN_SIGHT)) panel.add(item)
        if (fits) for (item in signs) panel.add(item)
        for (item in hazards.drop(IN_SIGHT)) panel.add(item)
        if (!fits && signs.isNotEmpty() && !older) {
            panel.button("Light or stop sign", "light") { screenManager.push(MissingSignScreen(carContext, main, missing)) }
        }
        return panel.build(this, main.map)
    }

    private companion object {
        /** So many tiles show without scrolling, with room for the two signs. */
        const val IN_SIGHT = 6
    }
}

/** For a car without room for them among the hazards. */
class MissingSignScreen(carContext: CarContext, private val main: MapScreen, private val missing: List<CarPlace>) : Screen(carContext) {
    private val pictures = ReportPictures(carContext)

    override fun onGetTemplate(): Template {
        val panel = CarPanel("What did the map miss?", grid = true)
        val colors = CarTheme.now(carContext.isDarkMode)
        for (sign in missing) {
            panel.add(
                CarPanel.Item(sign.title, icon = pictures.of(sign.icon, colors)) {
                    screenManager.popToRoot()
                    main.addSign(sign.id)
                },
            )
        }
        return panel.build(this, main.map)
    }
}

/** A light or a stop sign, but at which of the junctions around you? */
class WhichJunctionScreen(
    carContext: CarContext,
    private val main: MapScreen,
    private val kind: String,
    private val junctions: List<CarPlace>,
) : Screen(carContext) {
    private val pictures = ReportPictures(carContext)

    override fun onGetTemplate(): Template {
        val panel = CarPanel("At which junction?")
        val picture = pictures.of(kind, CarTheme.now(carContext.isDarkMode))
        for (junction in junctions) {
            panel.add(
                CarPanel.Item(junction.title, junction.detail, picture) {
                    screenManager.popToRoot()
                    main.addSignAt(kind, junction.id)
                },
            )
        }
        return panel.build(this, main.map)
    }
}

/** Which of your reports was wrong, or is over: a tap takes it off the map. */
class TakeBackScreen(carContext: CarContext, private val main: MapScreen, private val yours: List<CarPlace>) : Screen(carContext) {
    private val pictures = ReportPictures(carContext)

    override fun onGetTemplate(): Template {
        val panel = CarPanel("Take back which report?")
        val colors = CarTheme.now(carContext.isDarkMode)
        for (report in yours) {
            panel.add(
                CarPanel.Item(report.title, report.detail, pictures.of(report.icon, colors)) {
                    screenManager.popToRoot()
                    main.takeBack(report.id)
                },
            )
        }
        return panel.build(this, main.map)
    }
}
