package dev.holdfast.holdfast.car

import androidx.car.app.CarContext
import androidx.car.app.CarToast
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.Template

/** The nearest place of each kind that you can still reach, best first. */
class PlacesScreen(carContext: CarContext, private val main: MapScreen) : Screen(carContext) {
    private var places: List<Map<*, *>>? = null

    init {
        CarLink.ask("places", null) { answer ->
            if (answer is String) CarToast.makeText(carContext, answer, CarToast.LENGTH_LONG).show()
            places = (answer as? List<*>).orEmpty().map { it as Map<*, *> }
            invalidate()
        }
    }

    override fun onGetTemplate(): Template {
        val template = ListTemplate.Builder().setTitle("Nearest you can reach").setHeaderAction(Action.BACK)
        val places = places ?: return template.setLoading(true).build()
        val list = ItemList.Builder().setNoItemsMessage("Nowhere on your map is clear and near enough. Get indoors.")
        for (place in places) {
            list.addItem(
                Row.Builder()
                    .setTitle(place["title"] as String)
                    .addText(place["detail"] as String)
                    .setOnClickListener {
                        screenManager.pop()
                        main.request("go", place["id"])
                    }
                    .build(),
            )
        }
        return template.setSingleList(list.build()).build()
    }
}
