package dev.holdfast.holdfast.car

import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Template

/**
 * What did you see? One tap, and it is on the map where you were when this
 * page opened. The kinds stand in the driver's own order. What you reported
 * earlier can be taken back from here.
 */
class ReportScreen(carContext: CarContext, private val main: MapScreen) : Screen(carContext) {
    private var kinds: List<CarPlace>? = null
    private var yours = emptyList<CarPlace>()
    private var none = "Nothing to report from here."

    init {
        CarLink.ask("reportKinds", null) { answer ->
            if (answer is String) none = answer
            // Together, as a car counts how often a page changes.
            CarLink.ask("yourReports", null) { reports ->
                yours = CarPlace.list(reports)
                kinds = CarPlace.list(answer)
                invalidate()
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
        val signs = CarIcons.Signs(CarTheme.now(carContext.isDarkMode))
        for (kind in kinds) {
            panel.add(
                CarPanel.Item(kind.title, icon = signs.sign(kind.icon, orElse = "hazard")) {
                    screenManager.popToRoot()
                    main.report(kind.id, kind.title)
                },
            )
        }
        return panel.build(this, main.map)
    }
}

/** Which of your reports was wrong, or is over: a tap takes it off the map. */
class TakeBackScreen(carContext: CarContext, private val main: MapScreen, private val yours: List<CarPlace>) : Screen(carContext) {
    override fun onGetTemplate(): Template {
        val panel = CarPanel("Take back which report?")
        val signs = CarIcons.Signs(CarTheme.now(carContext.isDarkMode))
        for (report in yours) {
            panel.add(
                CarPanel.Item(report.title, report.detail, signs.sign(report.icon, orElse = "hazard")) {
                    screenManager.popToRoot()
                    main.takeBack(report.id)
                },
            )
        }
        return panel.build(this, main.map)
    }
}
