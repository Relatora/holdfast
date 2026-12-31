package dev.holdfast.holdfast.car

import android.os.Handler
import android.os.Looper
import androidx.car.app.CarContext
import androidx.car.app.CarToast
import androidx.car.app.Screen
import androidx.car.app.constraints.ConstraintManager
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.ItemList
import androidx.car.app.model.SearchTemplate
import androidx.car.app.model.Template

/**
 * Finds an address, a place or a name you saved. The page and its keyboard
 * are the car's: while you drive it takes your voice and no typing.
 */
class SearchScreen(
    carContext: CarContext,
    private val main: MapScreen,
    private val purpose: For,
    private val words: String = "",
) : Screen(carContext) {
    /** What the place that is picked is for. */
    enum class For(val hint: String) {
        GOING("Address, place or name"),
        STOPPING("Add a stop"),
        HOME("Where is home?"),
        WORK("Where is work?"),
    }

    private var places: List<CarPlace>? = null
    private var none = ""

    /** A choice is being carried out. */
    private var busy = false

    /** Answers to older words are thrown away. */
    private var question = 0
    private val soon = Handler(Looper.getMainLooper())

    /** What stands in the box, for when the list has changed under it. */
    private var typed = words

    init {
        look(words, finished = words.isNotEmpty())
    }

    private fun look(words: String, finished: Boolean) {
        typed = words
        val asked = ++question
        CarLink.ask("search", mapOf("words" to words, "finished" to finished)) { answer ->
            if (asked != question) return@ask
            places = CarPlace.list(answer)
            none = when {
                answer is String -> answer
                words.isBlank() -> "Say or type a name or an address."
                // Only finished words are looked up beyond the phone's own maps.
                finished -> "Nothing found. Try it with the town."
                else -> "Nothing on your maps yet. Press search for full addresses."
            }
            invalidate()
        }
    }

    private val callback = object : SearchTemplate.SearchCallback {
        override fun onSearchTextChanged(searchText: String) {
            soon.removeCallbacksAndMessages(null)
            soon.postDelayed({ look(searchText, finished = false) }, BETWEEN_LETTERS)
        }

        override fun onSearchSubmitted(searchText: String) {
            soon.removeCallbacksAndMessages(null)
            places = null
            invalidate()
            look(searchText, finished = true)
        }
    }

    override fun onGetTemplate(): Template {
        val template = SearchTemplate.Builder(callback)
            .setHeaderAction(Action.BACK)
            .setSearchHint(purpose.hint)
            .setInitialSearchText(words)
            // The places you go to most are listed first, and it would cover them.
            .setShowKeyboardByDefault(false)
        val places = places
        if (places == null || busy) return template.setLoading(true).build()
        if (purpose == For.GOING && places.any { it.icon == "recent" }) template.setActionStrip(editing())
        val signs = CarIcons.Signs(CarTheme.now(carContext.isDarkMode))
        val list = ItemList.Builder().setNoItemsMessage(none)
        for (place in places.take(carContext.room(ConstraintManager.CONTENT_LIMIT_TYPE_LIST))) {
            list.addItem(CarPanel.row(CarPanel.Item(place.title, place.detail, signs.sign(place.icon)) { pick(place) }))
        }
        return template.setItemList(list.build()).build()
    }

    /** A row of a search has no room for a button of its own. */
    private fun editing() = ActionStrip.Builder().addAction(
        Action.Builder().setTitle("Edit recent").setOnClickListener {
            screenManager.pushForResult(RecentScreen(carContext, main)) { changed ->
                if (changed == true) look(typed, finished = false)
            }
        }.build(),
    ).build()

    private fun pick(place: CarPlace) {
        when (purpose) {
            For.GOING -> return TripScreen.plan(this, main, place.id)
            For.STOPPING -> work("addStop", place.id)
            For.HOME, For.WORK -> work("saveAs", mapOf("kind" to purpose.name.lowercase(), "id" to place.id)) {
                val what = if (purpose == For.HOME) "home" else "work"
                CarToast.makeText(carContext, "${place.title} is now your $what.", CarToast.LENGTH_LONG).show()
                // The page of places was made without it.
                screenManager.popToRoot()
            }
        }
    }

    private fun work(what: String, arguments: Any, done: () -> Unit = { screenManager.pop() }) {
        busy = true
        invalidate()
        tell(what, arguments) { did ->
            busy = false
            if (did) done() else invalidate()
        }
    }

    private companion object {
        const val BETWEEN_LETTERS = 250L
    }
}
