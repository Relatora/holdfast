package dev.holdfast.holdfast.car

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * The line between the app on the phone and the car's screen.
 *
 * The trip, the hazards and every decision live in the Flutter app
 * (lib/car/car_link.dart). It sends what to show over the channel
 * `holdfast/car`; the last of each is kept here, because a car can connect
 * long after it was sent. What is pressed in the car goes back the same way
 * and is answered with null, or a sentence saying why not.
 *
 * Everything here runs on the main thread, as channels and the car library
 * both do.
 */
object CarLink {
    /** The app is running and answering, whether or not the phone shows it. */
    var phoneOpen = false
        private set
    var now: CarNow? = null
        private set
    var route: CarRoute? = null
        private set
    /** Where that road is slow. */
    var traffic: List<CarTraffic> = emptyList()
        private set
    var ways: List<CarWay> = emptyList()
        private set
    /** Where the trip goes, planned or under way. */
    var trip: CarTrip? = null
        private set
    var hazards: List<CarHazard> = emptyList()
        private set
    /** What you drive, as picked on the phone; on foot, somebody walking. */
    var vehicle: CarVehicle? = null
        private set
    var streets: CarStreets? = null
        private set
    var water: CarWater? = null
        private set

    private var channel: MethodChannel? = null
    private var carHere = false
    private val listeners = LinkedHashSet<Listener>()

    fun interface Listener {
        /** Something above changed; [what] is the message that did it. */
        fun onCarData(what: String)
    }

    /** Asks the phone for something. Tests put their own phone here. */
    internal var ask: (String, Any?, (Any?) -> Unit) -> Unit = ::askPhone

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "holdfast/car").apply {
            setMethodCallHandler { call, result ->
                if (receive(call.method, call.arguments)) result.success(carHere) else result.notImplemented()
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        receive("detached", null)
    }

    /**
     * A car's screen came on, or went. [done] once the app has dealt with it,
     * which on the way out includes writing down where the car stands: don't
     * end the app before.
     */
    fun carConnected(on: Boolean, done: () -> Unit = {}) {
        carHere = on
        // An app that has stopped answering must not be kept for ever.
        val main = Handler(Looper.getMainLooper())
        var told = false
        val once = Runnable {
            if (!told) done()
            told = true
        }
        main.postDelayed(once, PATIENCE)
        ask("connected", on) {
            main.removeCallbacks(once)
            once.run()
        }
    }

    private const val PATIENCE = 3_000L

    fun listen(listener: Listener) = listeners.add(listener)

    fun unlisten(listener: Listener) = listeners.remove(listener)

    /** One message from the phone; false when this version doesn't know it. */
    internal fun receive(method: String, arguments: Any?): Boolean {
        when (method) {
            "attached" -> phoneOpen = true
            "detached" -> {
                phoneOpen = false
                now = null
                route = null
                traffic = emptyList()
                ways = emptyList()
                trip = null
                vehicle = null
                hazards = emptyList()
                streets = null
                water = null
            }
            "now" -> now = CarNow.of(arguments as Map<*, *>)
            "route" -> {
                route = (arguments as Map<*, *>?)?.let(CarRoute::of)
                traffic = emptyList()
            }
            "traffic" -> traffic = CarTraffic.of(arguments as DoubleArray)
            "ways" -> ways = (arguments as List<*>).map { CarWay.of(it as Map<*, *>) }
            "vehicle" -> vehicle = CarVehicle.of(arguments as Map<*, *>)
            "trip" -> trip = (arguments as Map<*, *>?)?.let(CarTrip::of)
            "hazards" -> hazards = (arguments as List<*>).map { CarHazard.of(it as Map<*, *>) }
            "streets" -> streets = CarStreets.of(arguments as Map<*, *>)
            "water" -> water = CarWater.of(arguments as Map<*, *>)
            else -> return false
        }
        // A copy: a listener may leave while being told.
        listeners.toList().forEach { it.onCarData(method) }
        return true
    }

    private fun askPhone(method: String, arguments: Any?, done: (Any?) -> Unit) {
        val channel = channel ?: return done("Holdfast is still starting. Try again.")
        channel.invokeMethod(
            method,
            arguments,
            object : MethodChannel.Result {
                override fun success(result: Any?) = done(result)

                override fun error(code: String, message: String?, details: Any?) = done("That didn't work. Try again.")

                override fun notImplemented() = done("Holdfast is still starting. Try again.")
            },
        )
    }
}
