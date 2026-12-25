package dev.holdfast.holdfast.car

/** What the phone says, once a position (see lib/car/car_frame.dart). */
data class CarNow(
    val mode: Mode,
    val lat: Double,
    val lon: Double,
    /** Whether that is where you are, or only the middle of the map. */
    val known: Boolean,
    val heading: Float,
    val kmh: Int?,
    val speed: Speed?,
    val state: State,
    val headline: String,
    val detail: String,
    val destination: String,
    val nightVision: Boolean,
    /** One of [CarTheme], by name. */
    val theme: String?,
    val along: Double,
    val leftMeters: Double,
    val leftSeconds: Long,
    val arrives: Long,
    val next: Turn?,
    val then: Turn?,
    val alert: Ahead?,
) {
    enum class Mode { LOOKING, GUIDING, OFF_ROUTE, ARRIVED }

    /** The answer: nothing reaches you, something will, it has. */
    enum class State { CLEAR, SOON, NOW }

    /** What you go and may go, in the [unit] of the road; [plate] as in America, or else a red ring. */
    data class Speed(val now: Int, val unit: String, val limit: Int?, val over: Boolean, val plate: Boolean)

    /** A turn, and how far to it (or, for the one after, between the two). */
    data class Turn(val kind: String, val text: String, val meters: Double)

    /** [asks]: whether the driver can say if it is still there. */
    data class Ahead(val id: String, val title: String, val meters: Double, val asks: Boolean = true)

    companion object {
        fun of(m: Map<*, *>): CarNow {
            fun number(key: String) = (m[key] as Number?)?.toDouble() ?: 0.0
            fun turn(key: String) = (m[key] as Map<*, *>?)?.let {
                Turn(it["turn"] as String, it["text"] as String, (it["meters"] as Number).toDouble())
            }
            return CarNow(
                mode = when (m["mode"]) {
                    "guiding" -> Mode.GUIDING
                    "offRoute" -> Mode.OFF_ROUTE
                    "arrived" -> Mode.ARRIVED
                    else -> Mode.LOOKING
                },
                lat = number("lat"),
                lon = number("lon"),
                known = m["known"] == true,
                heading = number("heading").toFloat(),
                kmh = (m["kmh"] as Number?)?.toInt(),
                speed = (m["speed"] as Number?)?.let {
                    Speed(it.toInt(), m["unit"] as String, (m["limit"] as Number?)?.toInt(), m["over"] == true, m["plate"] == true)
                },
                state = when (m["state"]) {
                    "now" -> State.NOW
                    "soon" -> State.SOON
                    else -> State.CLEAR
                },
                headline = m["headline"] as String? ?: "",
                detail = m["detail"] as String? ?: "",
                destination = m["destination"] as String? ?: "",
                nightVision = m["nightVision"] == true,
                theme = m["theme"] as String?,
                along = number("along"),
                leftMeters = number("leftMeters"),
                leftSeconds = number("leftSeconds").toLong(),
                arrives = (m["arrives"] as Number?)?.toLong() ?: 0,
                next = turn("next"),
                then = turn("then"),
                alert = (m["alert"] as Map<*, *>?)?.let {
                    Ahead(
                        it["id"] as String,
                        it["title"] as String,
                        (it["meters"] as Number).toDouble(),
                        asks = it["asks"] != false,
                    )
                },
            )
        }
    }
}

/**
 * The road of a trip, how far along it the stops are, where they and the end
 * are, and how far along the stop signs and traffic lights.
 */
class CarRoute(
    val line: DoubleArray,
    val stops: DoubleArray,
    val places: DoubleArray,
    val stopSigns: DoubleArray,
    val lights: DoubleArray,
) {
    companion object {
        fun of(m: Map<*, *>) = CarRoute(
            m["line"] as DoubleArray,
            m["stops"] as DoubleArray? ?: DoubleArray(0),
            m["places"] as DoubleArray? ?: DoubleArray(0),
            m["stop"] as DoubleArray? ?: DoubleArray(0),
            m["light"] as DoubleArray? ?: DoubleArray(0),
        )
    }
}

/** The places a trip still calls at, the end last. */
data class CarTrip(val places: List<Place>, val minutes: Double, val distance: String, val arrive: String, val spoken: Boolean) {
    data class Place(val title: String, val detail: String)

    companion object {
        fun of(m: Map<*, *>) = CarTrip(
            (m["places"] as List<*>).map {
                val place = it as Map<*, *>
                Place(place["title"] as String, place["detail"] as String)
            },
            (m["minutes"] as Number).toDouble(),
            m["distance"] as String,
            m["arrive"] as String,
            m["spoken"] != false,
        )
    }
}

/** A hazard's ground, its cloud now, and where the cloud is in an hour. */
class CarHazard(
    val id: String,
    val label: String,
    val confirmed: Boolean,
    val lat: Double,
    val lon: Double,
    val radius: Double,
    val cloud: DoubleArray,
    val soon: DoubleArray,
) {
    companion object {
        fun of(m: Map<*, *>) = CarHazard(
            id = m["id"] as String,
            label = m["label"] as String,
            confirmed = m["confirmed"] as Boolean,
            lat = (m["lat"] as Number).toDouble(),
            lon = (m["lon"] as Number).toDouble(),
            radius = (m["radius"] as Number).toDouble(),
            cloud = m["cloud"] as DoubleArray,
            soon = m["soon"] as DoubleArray,
        )
    }
}

/** Many lines in one list; [ends] holds the index after each one's last point. */
class CarLines(val points: DoubleArray, val ends: IntArray) {
    companion object {
        fun of(m: Any?) = (m as Map<*, *>).let { CarLines(it["points"] as DoubleArray, it["ends"] as IntArray) }
    }
}

/** The rivers and lakes around you: shores to fill, and rivers drawn as a line. */
class CarWater(val areas: CarLines, val lines: CarLines) {
    companion object {
        fun of(m: Map<*, *>) = CarWater(CarLines.of(m["areas"]), CarLines.of(m["lines"]))
    }
}

/** The streets around you: lines of three widths, and the main roads' names. */
class CarStreets(val street: CarLines, val road: CarLines, val highway: CarLines, val names: List<Name>) {
    class Name(val text: String, val lat: Double, val lon: Double)

    companion object {
        fun of(m: Map<*, *>): CarStreets {
            return CarStreets(
                CarLines.of(m["street"]),
                CarLines.of(m["road"]),
                CarLines.of(m["highway"]),
                (m["names"] as List<*>).map {
                    val name = it as Map<*, *>
                    Name(name["name"] as String, name["lat"] as Double, name["lon"] as Double)
                },
            )
        }
    }
}
