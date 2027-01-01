package dev.holdfast.holdfast.car

import android.Manifest
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.car.app.AppManager
import androidx.car.app.CarContext
import androidx.car.app.CarToast
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.Alert
import androidx.car.app.model.AlertCallback
import androidx.car.app.model.CarColor
import androidx.car.app.model.CarText
import androidx.car.app.model.DateTimeWithZone
import androidx.car.app.model.Distance
import androidx.car.app.model.MessageTemplate
import androidx.car.app.model.ParkedOnlyOnClickListener
import androidx.car.app.model.Template
import androidx.car.app.navigation.model.MessageInfo
import androidx.car.app.navigation.model.NavigationTemplate
import androidx.car.app.navigation.model.RoutingInfo
import androidx.car.app.navigation.model.Step
import androidx.car.app.navigation.model.TravelEstimate
import androidx.car.app.versioning.CarAppApiLevels
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import java.util.TimeZone
import kotlin.math.max

/**
 * The car's one main screen. Not driving, it answers "am I safe here?" and
 * offers the way out; on a trip it gives the next turn.
 */
class MapScreen(
    carContext: CarContext,
    internal val map: CarMap,
    private val onLocationAllowed: () -> Unit = {},
) : Screen(carContext) {
    /** The phone is working something out for us. */
    private var busy = false

    /** What the template last showed: the car only needs to hear of changes. */
    private var shown: Any? = null

    /** Hazards already asked about, so each is asked about once. */
    private val asked = mutableSetOf<String>()
    private var asking: Pair<Int, String>? = null

    /** The hazard a way round is being offered for. */
    private var offering: String? = null

    /** The question whether to go to a closed place that is being asked. */
    private var closing: Long? = null

    private val listener = CarLink.Listener { what ->
        if (what == "now" || what == "attached" || what == "detached") {
            offer(CarLink.now?.detour)
            askClosed(CarLink.now?.closing)
            ask(CarLink.now?.alert)
            warn(CarLink.now)
            refresh()
            obey()
        }
    }

    init {
        map.onMine = ::offerTakeBack
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onCreate(owner: LifecycleOwner) {
                CarLink.listen(listener)
                main.postDelayed(giveUp, START_MILLIS)
            }

            override fun onDestroy(owner: LifecycleOwner) {
                CarLink.unlisten(listener)
                main.removeCallbacks(giveUp)
            }
        })
    }

    /** The app should have been up by now. */
    private var stuck = false
    private val main = Handler(Looper.getMainLooper())
    private val giveUp = Runnable {
        stuck = true
        refresh()
    }

    private fun refresh() {
        val content = content()
        if (content == shown) return
        shown = content
        invalidate()
    }

    /** Everything the template says, rounded the way it says it. */
    private fun content(): Any {
        val now = CarLink.now
        if (!locationAllowed()) return "ask"
        if (!CarLink.phoneOpen || now == null) return "starting" to stuck
        return listOf(
            busy, now.mode, now.state, now.headline, now.detail, now.nightVision, now.theme, now.light,
            now.next?.kind, now.next?.text, now.next?.let { CarFormat.rounded(it.meters) }, now.then?.text,
            CarFormat.rounded(now.leftMeters), CarFormat.minutes(now.leftSeconds), now.arrives / 60_000,
        )
    }

    override fun onGetTemplate(): Template {
        shown = content()
        val now = CarLink.now
        if (!locationAllowed()) return askForLocation()
        if (!CarLink.phoneOpen || now == null) {
            val words = if (stuck) {
                "Holdfast is waiting for your phone. When you have stopped, open it there. It appears here by itself."
            } else {
                "Getting your map ready"
            }
            return MessageTemplate.Builder(words)
                .setTitle("Holdfast")
                .setHeaderAction(Action.APP_ICON)
                .setLoading(!stuck)
                .build()
        }
        val template = NavigationTemplate.Builder().setActionStrip(actions(now)).setBackgroundColor(field(now))
        if (carContext.carAppApiLevel >= CarAppApiLevels.LEVEL_2) template.setMapActionStrip(map.actions())
        val next = now.next
        when {
            busy || now.mode == CarNow.Mode.OFF_ROUTE ->
                template.setNavigationInfo(RoutingInfo.Builder().setLoading(true).build())
            now.mode == CarNow.Mode.GUIDING && next != null -> template
                .setNavigationInfo(routing(next, now.then, now.lanes))
                .setDestinationTravelEstimate(CarFormat.estimate(now, warning(now)))
            else -> template.setNavigationInfo(MessageInfo.Builder(now.headline).setText(now.detail).build())
        }
        return template.build()
    }

    /** The answer, when it isn't "all clear"; a car too old to show it is told once (see [warn]). */
    private fun warning(now: CarNow): String? =
        now.headline.takeIf { now.state != CarNow.State.CLEAR && carContext.carAppApiLevel >= CarAppApiLevels.LEVEL_5 }

    private var warned = CarNow.State.CLEAR

    /** While driving the card shows the turn, and an older car has no line for a warning. */
    private fun warn(now: CarNow?) {
        val state = now?.takeIf { it.mode == CarNow.Mode.GUIDING }?.state ?: CarNow.State.CLEAR
        if (state > warned && carContext.carAppApiLevel < CarAppApiLevels.LEVEL_5) {
            CarToast.makeText(carContext, now!!.headline, CarToast.LENGTH_LONG).show()
        }
        warned = state
    }

    private fun locationAllowed() = WHERE.any {
        carContext.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
    }

    /** A phone that has never had Holdfast open can still be allowed here. */
    private fun askForLocation(): Template {
        val allow = Action.Builder()
            .setTitle("Allow location")
            .setOnClickListener(ParkedOnlyOnClickListener.create {
                carContext.requestPermissions(WHERE) { _, _ ->
                    if (locationAllowed()) {
                        onLocationAllowed()
                        CarLink.carConnected(true) // Follows you now, not at its next try.
                    } else {
                        val how = "Allow location for Holdfast in your phone's settings."
                        CarToast.makeText(carContext, how, CarToast.LENGTH_LONG).show()
                    }
                    invalidate()
                }
            })
            .build()
        return MessageTemplate.Builder("Holdfast needs your location to show where you are and guide you. The question appears on your phone.")
            .setTitle("Holdfast")
            .setHeaderAction(Action.APP_ICON)
            .addAction(allow)
            .build()
    }

    /**
     * The card has the theme's own colour, and turns amber or red with the
     * answer. The car's stock green and yellow would get black words.
     */
    private fun field(now: CarNow): CarColor =
        CarColor.createCustom(CarTheme.now(dark = false).card(now.state), CarTheme.now(dark = true).card(now.state))

    private fun routing(next: CarNow.Turn, then: CarNow.Turn?, lanes: List<CarNow.LaneHint>): RoutingInfo {
        fun step(turn: CarNow.Turn, lanes: List<CarNow.LaneHint> = emptyList()) =
            Step.Builder(turn.text).setManeuver(CarIcons.maneuver(turn.kind)).apply {
                if (lanes.isEmpty()) return@apply
                for (lane in lanes) addLane(CarIcons.lane(lane))
                setLanesImage(CarIcons.lanes(lanes))
            }.build()
        return RoutingInfo.Builder()
            .setCurrentStep(step(next, lanes), CarFormat.distance(next.meters))
            .apply { if (then != null) setNextStep(step(then)) }
            .build()
    }

    private fun actions(now: CarNow): ActionStrip {
        // The car hides its buttons after a few seconds, and the next press only
        // brings them back. What can't wait for a second press stays in sight.
        fun button(title: String, first: Boolean = false, stays: Boolean = false, press: () -> Unit) = Action.Builder()
            .setTitle(title)
            .setOnClickListener(press)
            .apply {
                if (first) mainButton(carContext)
                if (stays && carContext.carAppApiLevel >= CarAppApiLevels.LEVEL_5) setFlags(Action.FLAG_IS_PERSISTENT)
            }
            .build()
        val strip = ActionStrip.Builder()
        val safe = now.state == CarNow.State.CLEAR
        when (now.mode) {
            CarNow.Mode.LOOKING -> {
                val wayOut = button("Way out", first = !safe, stays = !safe) { request("wayOut") }
                val search = button("Search", first = safe) { open(SearchScreen(carContext, this, SearchScreen.For.GOING)) }
                val places = button("Places") { open(PlacesScreen(carContext, this)) }
                val report = button("Report", stays = true) { open(ReportScreen(carContext, this)) }
                // With something here or coming, the way out matters most.
                // Beside the music only the first three have room.
                for (one in if (safe) listOf(search, places, report, wayOut) else listOf(wayOut, search, report, places)) strip.addAction(one)
            }
            CarNow.Mode.ARRIVED -> strip.addAction(button("Done", first = true) { request("end") })
            else -> strip
                .addAction(button("Trip", first = true) { open(TripScreen(carContext, this)) })
                .addAction(button("Report", stays = true) { open(ReportScreen(carContext, this)) })
                .addAction(button("Way out", stays = !safe) { request("wayOut") })
                .addAction(button("End") { request("end") })
        }
        return strip.build()
    }

    /** Has the phone do [what], and says so here if it can't. */
    internal fun request(what: String, arguments: Any? = null) {
        map.recentre()
        working(what, arguments) {}
    }

    /** [request], and then [done] if the phone could. */
    internal fun working(what: String, arguments: Any?, done: () -> Unit) {
        if (busy) return
        busy = true
        refresh()
        tell(what, arguments) { did ->
            busy = false
            refresh()
            if (did) done()
            obey()
        }
    }

    /** Another app took over: the trip waits here, with "Go" on it. */
    internal fun showPaused() {
        screenManager.popToRoot()
        screenManager.push(TripScreen(carContext, this, paused = true))
    }

    /** On with the trip that was paused, unless it is under way again. */
    internal fun goOn() {
        val mode = CarLink.now?.mode
        if (CarLink.trip == null || mode == CarNow.Mode.GUIDING || mode == CarNow.Mode.OFF_ROUTE) return
        screenManager.popToRoot()
        request("start")
    }

    /** Not while the phone is busy: what it answers may close the page again. */
    private fun open(screen: Screen) {
        if (!busy) screenManager.push(screen)
    }

    /**
     * Reports [kind]. It is one tap, so there is one to undo it with too: a
     * finger slips easily in a moving car.
     */
    internal fun report(kind: String, title: String) = working("report", kind) {
        showReported(title, kind)
    }

    private fun showReported(title: String, kind: String) {
        map.cheer(kind)
        if (carContext.carAppApiLevel < CarAppApiLevels.LEVEL_5) {
            say("$title is on the map. To take it back, press Report.")
        } else {
            carContext.getCarService(AppManager::class.java).showAlert(reported(title))
        }
    }

    /**
     * Adds a road sign that the map lacks. The phone says at which junction, so
     * that the wrong one can be taken back at once.
     */
    internal fun addSign(kind: String) = addSign(kind, "addSign", kind)

    /** Adds it at the junction that was picked, when the phone wasn't sure. */
    internal fun addSignAt(kind: String, junction: String) = addSign(kind, "addSignAt", junction)

    private fun addSign(kind: String, how: String, argument: String) {
        if (busy) return
        busy = true
        refresh()
        CarLink.ask(how, argument) { answer ->
            busy = false
            refresh()
            val what = (answer as? Map<*, *>)?.get("what") as? String
            val which = CarPlace.list((answer as? Map<*, *>)?.get("which"))
            when {
                which.isNotEmpty() -> screenManager.push(WhichJunctionScreen(carContext, this, kind, which))
                what == null -> say(answer as? String ?: "That could not be added.")
                carContext.carAppApiLevel < CarAppApiLevels.LEVEL_5 -> say(what)
                else -> {
                    map.cheer(kind)
                    carContext.getCarService(AppManager::class.java).showAlert(added(what, answer["whoSees"] as? String))
                }
            }
            obey()
        }
    }

    /** [what] was added where, and in the second line who gets to see it. */
    internal fun added(what: String, whoSees: String?): Alert = Alert.Builder(REPORTED, CarText.create(what), UNDO_MILLIS)
        .apply { whoSees?.let { setSubtitle(CarText.create(it)) } }
        .addAction(Action.Builder().setTitle("Take it back").setOnClickListener { takeBack() }.build())
        .addAction(Action.Builder().setTitle("OK").setOnClickListener {}.build())
        .build()

    private fun say(words: String) = CarToast.makeText(carContext, words, CarToast.LENGTH_LONG).show()

    internal fun reported(title: String): Alert =
        Alert.Builder(REPORTED, CarText.create("$title is on the map"), UNDO_MILLIS)
            .setSubtitle(CarText.create("Others see it as soon as your phone is online."))
            .addAction(
                Action.Builder().setTitle("Take it back").setOnClickListener { takeBack() }.build(),
            )
            .addAction(Action.Builder().setTitle("OK").setOnClickListener {}.build())
            .build()

    /** Takes back the last report, or the one with [id]. */
    internal fun takeBack(id: String? = null) = tell("takeBack", id) { did ->
        if (did) CarToast.makeText(carContext, "Taken back.", CarToast.LENGTH_SHORT).show()
    }

    /**
     * A press on your own report, however long ago you made it. Asked first:
     * the finger may have been after the map. (Cars that pass on presses show
     * alerts as well.)
     */
    private fun offerTakeBack(report: CarMap.Mine) {
        if (carContext.carAppApiLevel < CarAppApiLevels.LEVEL_5) return
        carContext.getCarService(AppManager::class.java).showAlert(takeBackAlert(report))
    }

    internal fun takeBackAlert(report: CarMap.Mine): Alert =
        Alert.Builder(TAKE_BACK, CarText.create("Your report: ${report.title}"), ASK_MILLIS)
            .setSubtitle(CarText.create("Taken back, it goes off everybody's map."))
            .addAction(Action.Builder().setTitle("Take it back").setOnClickListener { takeBack(report.id) }.build())
            .addAction(Action.Builder().setTitle("Keep it").setOnClickListener {}.build())
            .build()

    // --- "Hey Google"

    /** What was asked for by voice, and when: it may be what started the app. */
    private var heard: Heard? = null

    private class Heard(val link: String, val search: Boolean, val at: Long)

    /** Does what the assistant passes on, as soon as that is possible. */
    internal fun hear(link: String, search: Boolean) {
        heard = Heard(link, search, SystemClock.uptimeMillis())
        // Not at once: this may be the very screen that is being opened.
        main.post(::obey)
    }

    private fun obey() {
        val asked = heard ?: return
        if (busy || !locationAllowed() || !CarLink.phoneOpen || CarLink.now == null) return
        heard = null
        // Nobody waits this long and still wants it to happen by itself.
        if (SystemClock.uptimeMillis() - asked.at > PATIENCE_MILLIS) return
        // A page about another trip goes first: closing it ends that trip.
        if (!asked.link.startsWith("geo.action")) screenManager.popToRoot()
        busy = true
        refresh()
        CarLink.ask("hear", mapOf("link" to asked.link, "search" to asked.search)) { answer ->
            busy = false
            refresh()
            if (answer is String) say(answer)
            (answer as? Map<*, *>)?.let(::show)
            obey()
        }
    }

    /** What came of it: see CarHeard in lib/car/car_voice.dart. */
    private fun show(heard: Map<*, *>) {
        (heard["says"] as String?)?.let(::say)
        (heard["reported"] as String?)?.let { showReported(it, heard["kind"] as String? ?: "") }
        val words = heard["words"] as String? ?: ""
        val page = heard["page"] as String? ?: return
        if (page == "back" && screenManager.stackSize > 1) return screenManager.pop()
        screenManager.popToRoot()
        map.recentre()
        when (page) {
            "search" -> open(SearchScreen(carContext, this, SearchScreen.For.GOING, words))
            "addStop" -> open(SearchScreen(carContext, this, SearchScreen.For.STOPPING, words))
            "plan" -> TripScreen.plan(this, this, words)
            "trip" -> open(TripScreen(carContext, this))
            "report" -> open(ReportScreen(carContext, this))
        }
    }

    // --- A way round what is on the road

    /**
     * Offers it once, with the car's own bar running down. The phone goes by
     * its own clock, so it goes round also where the car shows no alerts.
     */
    private fun offer(detour: CarNow.Detour?) {
        // The same hazard may be asked about again, on other terms.
        val terms = detour?.let { "${it.id} ${it.cost}" }
        if (terms == offering) return
        val alerts = carContext.carAppApiLevel >= CarAppApiLevels.LEVEL_5
        if (offering != null && alerts) carContext.getCarService(AppManager::class.java).dismissAlert(DETOUR)
        offering = terms
        if (detour == null) return
        if (alerts) carContext.getCarService(AppManager::class.java).showAlert(detourAlert(detour)) else say("${detour.title}. ${detour.cost}")
    }

    internal fun detourAlert(detour: CarNow.Detour): Alert {
        fun button(title: String, go: Boolean) = Action.Builder().setTitle(title).setOnClickListener {
            CarLink.ask("detour", go) {}
        }
        return Alert.Builder(
            DETOUR,
            CarText.create("${detour.title}, ${CarFormat.spoken(detour.meters)}"),
            max(MIN_ALERT_MILLIS, detour.left ?: ASK_MILLIS),
        )
            .setSubtitle(CarText.create(detour.cost))
            .addAction(button("Go around", true).apply { mainButton(carContext) }.build())
            .addAction(button("Stay on", false).build())
            .setCallback(object : AlertCallback {
                // Waved away is a no. Run out is not: the phone goes round.
                override fun onCancel(reason: Int) {
                    if (reason == AlertCallback.REASON_USER_ACTION) CarLink.ask("detour", false) {}
                }

                override fun onDismiss() = Unit
            })
            .build()
    }

    // --- "It will be closed"

    /** Like [offer]: the phone keeps the time, and goes on where there are no alerts. */
    private fun askClosed(question: CarNow.Closing?) {
        if (question?.id == closing) return
        val alerts = carContext.carAppApiLevel >= CarAppApiLevels.LEVEL_5
        if (closing != null && alerts) carContext.getCarService(AppManager::class.java).dismissAlert(CLOSED)
        closing = question?.id
        if (question == null) return
        if (alerts) carContext.getCarService(AppManager::class.java).showAlert(closedAlert(question)) else say("${question.title}. ${question.detail}")
    }

    /** Swiping it away is no answer, and no answer is to go: only the button says no. */
    internal fun closedAlert(question: CarNow.Closing): Alert {
        fun button(title: String, go: Boolean) = Action.Builder().setTitle(title).setOnClickListener {
            CarLink.ask("closing", go) {}
        }
        return Alert.Builder(CLOSED, CarText.create(question.title), max(MIN_ALERT_MILLIS, question.left))
            .setSubtitle(CarText.create(question.detail))
            .addAction(button("Continue", true).apply { mainButton(carContext) }.build())
            .addAction(button(if (question.underWay) "End trip" else "Cancel", false).build())
            .build()
    }

    // --- "Still there?"

    private fun ask(ahead: CarNow.Ahead?) {
        asking?.let { (id, hazard) ->
            // Answered on the phone, or passed.
            if (ahead?.id != hazard) {
                asking = null
                carContext.getCarService(AppManager::class.java).dismissAlert(id)
            }
        }
        if (ahead == null || ahead.id in asked) return
        asked += ahead.id
        if (carContext.carAppApiLevel < CarAppApiLevels.LEVEL_5) return
        val id = ahead.id.hashCode()
        asking = id to ahead.id
        fun answer(there: Boolean?) {
            if (asking?.first != id) return
            asking = null
            CarLink.ask("answer", mapOf("id" to ahead.id, "there" to there)) {}
        }
        val alert = Alert.Builder(id, CarText.create(CarFormat.title(ahead)), ASK_MILLIS)
            .apply {
                if (ahead.asks) {
                    setSubtitle(CarText.create("Is it still there?"))
                    addAction(Action.Builder().setTitle("Still there").setOnClickListener { answer(true) }.build())
                    addAction(Action.Builder().setTitle("Gone").setOnClickListener { answer(false) }.build())
                } else {
                    setSubtitle(CarText.create("From an official source."))
                    addAction(Action.Builder().setTitle("OK").setOnClickListener { answer(null) }.build())
                }
            }
            .setCallback(object : AlertCallback {
                // Not answering is no answer: the phone may still be asked.
                override fun onCancel(reason: Int) = Unit

                override fun onDismiss() = Unit
            })
            .build()
        carContext.getCarService(AppManager::class.java).showAlert(alert)
    }

    private companion object {
        const val ASK_MILLIS = 12_000L
        const val UNDO_MILLIS = 8_000L
        const val PATIENCE_MILLIS = 60_000L

        /** The alert's number; the others have a hazard's. */
        const val REPORTED = 1
        const val DETOUR = 2
        const val TAKE_BACK = 3
        const val CLOSED = 4
        const val MIN_ALERT_MILLIS = 1_000L

        /** Longer than the slowest phone takes to start the app. */
        const val START_MILLIS = 30_000L
        val WHERE = listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
    }
}

/** In the theme's colour: the one button of a screen that matters most. */
internal fun Action.Builder.mainButton(car: CarContext) {
    if (car.carAppApiLevel < CarAppApiLevels.LEVEL_4) return
    setFlags(Action.FLAG_PRIMARY)
    setBackgroundColor(CarColor.createCustom(CarTheme.withCar(dark = false).button, CarTheme.withCar(dark = true).button))
}

/** Distances and times the way the phone writes them. */
internal object CarFormat {
    /** To the nearest 10 m near by, 50 m further off, then 100 m. */
    fun rounded(meters: Double): Long {
        val step = if (meters < 300) 10 else if (meters < 1000) 50 else 100
        return Math.round(meters / step) * step
    }

    fun distance(meters: Double): Distance {
        val m = rounded(meters)
        return when {
            m < 1000 -> Distance.create(m.toDouble(), Distance.UNIT_METERS)
            m < 10_000 -> Distance.create(m / 1000.0, Distance.UNIT_KILOMETERS_P1)
            else -> Distance.create(Math.round(m / 1000.0).toDouble(), Distance.UNIT_KILOMETERS)
        }
    }

    fun spoken(meters: Double): String {
        val m = rounded(meters)
        return if (m < 1000) "$m m" else "${m / 1000}.${m % 1000 / 100} km"
    }

    /** "Flood ahead, 400 m", or only "Flood here" once you are at it. */
    fun title(ahead: CarNow.Ahead): String =
        if (ahead.meters < HERE_METERS) ahead.title else "${ahead.title}, ${spoken(ahead.meters)}"

    /** Rounded up, as on the phone: the last minute of a trip isn't "0 min". */
    fun minutes(seconds: Long): Long = (maxOf(0, seconds) + 59) / 60

    /** [warning] stands under it: what the colour of the card is about. */
    fun estimate(now: CarNow, warning: String? = null): TravelEstimate =
        TravelEstimate.Builder(distance(now.leftMeters), DateTimeWithZone.create(now.arrives, TimeZone.getDefault()))
            // The car drops the seconds; the time of arrival keeps them.
            .setRemainingTimeSeconds(minutes(now.leftSeconds) * 60)
            .apply { if (warning != null) setTripText(CarText.create(warning)) }
            .build()

    /** Where the phone's title changes from "ahead" to "here" (HazardAhead.title). */
    private const val HERE_METERS = 15.0
}
