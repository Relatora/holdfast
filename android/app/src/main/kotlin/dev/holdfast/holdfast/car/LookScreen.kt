package dev.holdfast.holdfast.car

import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.constraints.ConstraintManager
import androidx.car.app.model.Template
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner

/**
 * The colours of the map, and whether they are the light or the dark ones.
 * The phone keeps the choice, so it is the same there; the map beside this
 * page changes at once.
 *
 * Light or dark is one press and can't wait for a stop when the sun is low.
 * Nine pictures to compare are for a parked car.
 *
 * A car counts the pages of an app and closes it after the fifth. A page whose
 * titles stay the same is not a new one, so what is picked shows in the
 * pictures and by the colour of the button, and never in words.
 *
 * [from]: the first theme on this page, where one has no room for all.
 */
class LookScreen(carContext: CarContext, private val main: MapScreen, private val from: Int = 0) : Screen(carContext) {
    private val pictures = LookPictures()
    private var shown: Any? = null

    private val listener = CarLink.Listener { what ->
        if (what == "detached" || what == "attached") return@Listener screenManager.popToRoot()
        if (what == "now" && content() != shown) invalidate()
    }

    init {
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onCreate(owner: LifecycleOwner) {
                CarLink.listen(listener)
            }

            override fun onDestroy(owner: LifecycleOwner) {
                CarLink.unlisten(listener)
            }
        })
    }

    private fun content(): Any? = CarLink.now?.let { listOf(it.theme, it.light, it.nightVision) }

    override fun onGetTemplate(): Template {
        shown = content()
        val now = CarLink.now
        val panel = CarPanel("Colours", grid = true)
        if (now?.nightVision == true) {
            panel.none = "Night vision is on, and has its own red. Turn it off on your phone to see your colours again."
            return panel.build(this, main.map)
        }
        val beside = CarPanel.beside(carContext)
        val light = CarLight.of(now?.light)
        val items = CarTheme.entries.mapTo(mutableListOf()) { theme ->
            CarPanel.Item(
                theme.title,
                icon = pictures.of(CarTheme.look(theme, carContext.isDarkMode), theme == CarTheme.of(now?.theme)),
                parked = true,
            ) { pick("theme", theme.name.lowercase()) }
        }
        if (beside) {
            for (one in CarLight.entries) {
                panel.button(one.title, one.icon, first = one == light) { pick("light", one.name.lowercase()) }
            }
        } else {
            // It has no buttons over the map. What it is now needs no tile.
            val signs = CarIcons.Signs(CarTheme.now(carContext.isDarkMode))
            for (one in CarLight.entries) if (one != light) {
                items += CarPanel.Item(one.title, icon = signs.sign(one.icon)) { pick("light", one.name.lowercase()) }
            }
        }
        val room = carContext.room(ConstraintManager.CONTENT_LIMIT_TYPE_GRID)
        val left = items.drop(from)
        if (left.size <= room) {
            left.forEach(panel::add)
        } else {
            left.take(room - 1).forEach(panel::add)
            val more = CarIcons.Signs(CarTheme.now(carContext.isDarkMode)).sign("palette")
            panel.add(CarPanel.Item("More", icon = more) { screenManager.push(LookScreen(carContext, main, from + room - 1)) })
        }
        return panel.build(this, main.map)
    }

    private fun pick(what: String, name: String) = tell(what, name) { did ->
        // An older car shows the map only once this page is gone.
        if (did && !CarPanel.beside(carContext)) screenManager.popToRoot()
    }
}
