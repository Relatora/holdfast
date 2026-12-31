package dev.holdfast.holdfast.car

import androidx.car.app.CarContext
import androidx.car.app.CarToast
import androidx.car.app.Screen
import androidx.car.app.constraints.ConstraintManager
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.CarIcon
import androidx.car.app.model.GridItem
import androidx.car.app.model.GridTemplate
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.OnClickListener
import androidx.car.app.model.ParkedOnlyOnClickListener
import androidx.car.app.model.Row
import androidx.car.app.model.Template
import androidx.car.app.navigation.model.MapController
import androidx.car.app.navigation.model.MapWithContentTemplate
import androidx.car.app.versioning.CarAppApiLevels

/** A place as the phone lists it (lib/car/car_places.dart). */
class CarPlace(val id: String, val title: String, val detail: String, val icon: String) {
    companion object {
        fun list(answer: Any?): List<CarPlace> = (answer as? List<*>).orEmpty().map {
            val place = it as Map<*, *>
            CarPlace(
                place["id"] as String,
                place["title"] as String,
                place["detail"] as String? ?: "",
                place["icon"] as String? ?: "address",
            )
        }
    }
}

/**
 * A list or a grid of choices. In a current car it stands beside the map with
 * its buttons over it; a car from before that (API level 7) gets the same
 * choices on a page of their own, the buttons first.
 */
class CarPanel(private val title: String, private val grid: Boolean = false) {
    class Item(
        val title: String,
        val detail: String = "",
        val icon: CarIcon? = null,
        /** The car shows that a tap opens something. */
        val opens: Boolean = false,
        /** Only while the car stands: it says so itself when it doesn't. */
        val parked: Boolean = false,
        val press: (() -> Unit)? = null,
    ) {
        internal val listener: OnClickListener?
            get() = press?.let { if (parked) ParkedOnlyOnClickListener.create { it() } else OnClickListener { it() } }
    }

    private class Button(val title: String, val icon: String, val first: Boolean, val press: () -> Unit)

    private val items = mutableListOf<Item>()
    private val buttons = mutableListOf<Button>()

    /** Said when there is nothing to list. */
    var none = "Nothing here."
    var loading = false

    fun add(item: Item) = apply { items += item }

    /** [first]: the one that matters most, in the theme's colour. */
    fun button(title: String, icon: String, first: Boolean = false, press: () -> Unit) = apply {
        buttons += Button(title, icon, first, press)
    }

    fun build(screen: Screen, map: CarMap): Template {
        val car = screen.carContext
        val beside = beside(car)
        val signs = CarIcons.Signs(CarTheme.now(car.isDarkMode))
        val all = if (beside) {
            items
        } else {
            buttons.map { Item(it.title, icon = signs.sign(it.icon), press = it.press) } + items
        }
        val content = if (grid) grid(car, all) else list(car, all)
        if (!beside) return content
        val template = MapWithContentTemplate.Builder()
            .setContentTemplate(content)
            .setMapController(MapController.Builder().setMapActionStrip(map.actions()).build())
        if (buttons.isNotEmpty()) template.setActionStrip(strip(car))
        return template.build()
    }

    private fun strip(car: CarContext) = ActionStrip.Builder().apply {
        for (button in buttons.take(4)) {
            addAction(
                Action.Builder()
                    .setTitle(button.title)
                    .setOnClickListener(button.press)
                    .apply { if (button.first) mainButton(car) }
                    .build(),
            )
        }
    }.build()

    private fun list(car: CarContext, all: List<Item>): Template {
        val template = ListTemplate.Builder().setTitle(title).setHeaderAction(Action.BACK)
        if (loading) return template.setLoading(true).build()
        val list = ItemList.Builder().setNoItemsMessage(none)
        for (item in all.take(car.room(ConstraintManager.CONTENT_LIMIT_TYPE_LIST))) list.addItem(row(item))
        return template.setSingleList(list.build()).build()
    }

    private fun grid(car: CarContext, all: List<Item>): Template {
        val template = GridTemplate.Builder().setTitle(title).setHeaderAction(Action.BACK)
        if (loading) return template.setLoading(true).build()
        val list = ItemList.Builder().setNoItemsMessage(none)
        for (item in all.take(car.room(ConstraintManager.CONTENT_LIMIT_TYPE_GRID))) {
            list.addItem(
                GridItem.Builder()
                    .setTitle(item.title)
                    .setImage(item.icon!!, GridItem.IMAGE_TYPE_LARGE)
                    .apply {
                        if (item.detail.isNotEmpty()) setText(item.detail)
                        item.listener?.let(::setOnClickListener)
                    }
                    .build(),
            )
        }
        return template.setSingleList(list.build()).build()
    }

    companion object {
        /** Whether the list stands beside the map, with buttons over that. */
        fun beside(car: CarContext) = car.carAppApiLevel >= CarAppApiLevels.LEVEL_7

        fun row(item: Item): Row = Row.Builder()
            .setTitle(item.title)
            .apply {
                if (item.detail.isNotEmpty()) addText(item.detail)
                item.icon?.let { setImage(it, Row.IMAGE_TYPE_LARGE) }
                if (item.opens) setBrowsable(true)
                item.listener?.let(::setOnClickListener)
            }
            .build()
    }
}

/** How many entries this car shows; every car has room for six. */
internal fun CarContext.room(type: Int): Int =
    if (carAppApiLevel < CarAppApiLevels.LEVEL_2) 6 else getCarService(ConstraintManager::class.java).getContentLimit(type)

/**
 * Has the phone do [what]. If it can't, says why in the car; [done] is told
 * whether it did.
 */
internal fun Screen.tell(what: String, arguments: Any? = null, done: (Boolean) -> Unit = {}) {
    CarLink.ask(what, arguments) { problem ->
        if (problem is String) CarToast.makeText(carContext, problem, CarToast.LENGTH_LONG).show()
        done(problem !is String)
    }
}
