package dev.holdfast.holdfast.car

import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.MessageTemplate
import androidx.car.app.model.Template

/**
 * Where you navigated to lately, to take off the list: one by one, or all at
 * once. Its result is true once something is gone.
 */
class RecentScreen(carContext: CarContext, private val main: MapScreen) : Screen(carContext) {
    private var places: List<CarPlace>? = null

    init {
        load()
    }

    private fun load() = CarLink.ask("recent", null) { answer ->
        places = CarPlace.list(answer)
        invalidate()
    }

    override fun onGetTemplate(): Template {
        val panel = CarPanel("Remove which trip?")
        val places = places ?: return panel.apply { loading = true }.build(this, main.map)
        panel.none = "No recent trips."
        val signs = CarIcons.Signs(CarTheme.now(carContext.isDarkMode))
        if (places.isNotEmpty()) {
            panel.button("Remove all", "bin") { ask("Remove all recent trips? Home, work and saved places stay.", null) }
        }
        for (place in places) {
            panel.add(
                CarPanel.Item(place.title, place.detail, signs.quiet("bin")) {
                    ask("Remove \u201c${place.title}\u201d from your recent trips?", place.id)
                },
            )
        }
        return panel.build(this, main.map)
    }

    private fun ask(question: String, id: String?) = screenManager.pushForResult(SureScreen(carContext, question)) { sure ->
        if (sure == true) tell("forget", id) {
            setResult(true)
            load()
        }
    }
}

/** A question with "Remove" and "Keep". Going back keeps. */
class SureScreen(carContext: CarContext, private val question: String) : Screen(carContext) {
    override fun onGetTemplate(): Template {
        fun answer(title: String, sure: Boolean) = Action.Builder().setTitle(title).setOnClickListener {
            setResult(sure)
            finish()
        }
        return MessageTemplate.Builder(question)
            .setTitle("Recent trips")
            .setHeaderAction(Action.BACK)
            .addAction(answer("Remove", true).apply { mainButton(carContext) }.build())
            .addAction(answer("Keep", false).build())
            .build()
    }
}
