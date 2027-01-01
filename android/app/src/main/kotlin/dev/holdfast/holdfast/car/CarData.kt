package dev.holdfast.holdfast.car

/** What the phone says, once a position (see lib/car/car_frame.dart). */
data class CarNow(
    val mode: Mode,
    val lat: Double,
    val lon: Double,
    /** Whether that is where you are, or only the middle of the map. */
    val known: Boolean,
    val heading: Float,
    /** Standing still with no trip under way: only then may signs move. */
    val stopped: Boolean,
    val kmh: Int?,
    val speed: Speed?,
    val state: State,
    val headline: String,
    val detail: String,
    val destination: String,
    val nightVision: Boolean,
    /** One of [CarTheme], by name. */
    val theme: String?,
    /** One of [CarLight], by name. */
    val light: String?,
    val along: Double,
    val leftMeters: Double,
    val leftSeconds: Long,
    val arrives: Long,
    val next: Turn?,
    val then: Turn?,
    val alert: Ahead?,
    /** The stop sign or railway crossing you are about to come to. */
    val sign: SignAhead?,
    /** Something is on the road, and there is a way round it. */
    val detour: Detour? = null,
    /** Where the trip goes will be closed: whether to go at all. */
    val closing: Closing? = null,
    /** The lanes before the next turn, from the left, once it is time to change over. */
    val lanes: List<LaneHint> = emptyList(),
) {
    /** The arrows on a lane (lib/routing/lanes.dart) and the one of them to follow, 0 when it isn't the lane to be in. */
    data class LaneHint(val arrows: Int, val take: Int)

    enum class Mode { LOOKING, GUIDING, OFF_ROUTE, ARRIVED }

    /** The answer: nothing reaches you, something will, it has. */
    enum class State { CLEAR, SOON, NOW }

    /** What you go and may go, in the [unit] of the road; [plate] as in America, or else a red ring. */
    data class Speed(val now: Int, val unit: String, val limit: Int?, val over: Boolean, val plate: Boolean)

    /** A turn, and how far to it (or, for the one after, between the two). */
    data class Turn(val kind: String, val text: String, val meters: Double)

    /** [asks]: whether the driver can say if it is still there. */
    data class Ahead(val id: String, val title: String, val meters: Double, val asks: Boolean = true)

    /** Taken by itself in [left] milliseconds, unless that is null. */
    data class Detour(val id: String, val title: String, val meters: Double, val cost: String, val left: Long?)

    /** The phone goes on by itself in [left] milliseconds. */
    data class Closing(val id: Long, val title: String, val detail: String, val underWay: Boolean, val left: Long)

    data class SignAhead(val kind: RoadSign, val meters: Double)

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
                stopped = m["stopped"] == true,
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
                light = m["light"] as String?,
                along = number("along"),
                leftMeters = number("leftMeters"),
                leftSeconds = number("leftSeconds").toLong(),
                arrives = (m["arrives"] as Number?)?.toLong() ?: 0,
                next = turn("next"),
                then = turn("then"),
                lanes = (m["lanes"] as List<*>?).orEmpty().map { (it as Number).toInt() }.chunked(2) { (arrows, take) -> LaneHint(arrows, take) },
                alert = (m["alert"] as Map<*, *>?)?.let {
                    Ahead(
                        it["id"] as String,
                        it["title"] as String,
                        (it["meters"] as Number).toDouble(),
                        asks = it["asks"] != false,
                    )
                },
                sign = (m["sign"] as Map<*, *>?)?.let {
                    val kind = RoadSign.named(it["kind"]) ?: return@let null
                    SignAhead(kind, (it["meters"] as Number).toDouble())
                },
                detour = (m["detour"] as Map<*, *>?)?.let {
                    Detour(
                        it["id"] as String,
                        it["title"] as String,
                        (it["meters"] as Number).toDouble(),
                        it["cost"] as String,
                        (it["left"] as Number?)?.toLong(),
                    )
                },
                closing = (m["closing"] as Map<*, *>?)?.let {
                    Closing(
                        (it["id"] as Number).toLong(),
                        it["title"] as String,
                        it["detail"] as String,
                        it["underWay"] == true,
                        (it["left"] as Number).toLong(),
                    )
                },
            )
        }
    }
}

/** What stands on the road ahead, as lib/routing/road_signs.dart names it. */
enum class RoadSign(val title: String) {
    STOP("Stop sign"),
    LIGHT("Traffic lights"),
    RAIL("Railway crossing");

    /** What the phone calls it. */
    val id = name.lowercase()

    companion object {
        fun named(id: Any?) = entries.firstOrNull { it.id == id }
    }
}

/**
 * The road of a trip, how far along it the stops are, where they and the end
 * are, and how far along which signs.
 */
class CarRoute(
    val line: DoubleArray,
    val stops: DoubleArray,
    val places: DoubleArray,
    val signs: Map<RoadSign, DoubleArray>,
) {
    companion object {
        fun of(m: Map<*, *>) = CarRoute(
            m["line"] as DoubleArray,
            m["stops"] as DoubleArray? ?: DoubleArray(0),
            m["places"] as DoubleArray? ?: DoubleArray(0),
            RoadSign.entries.associateWith { m[it.id] as DoubleArray? ?: DoubleArray(0) },
        )
    }
}

/** What the traffic runs into on a stretch of your road, from and to so many metres down it. */
class CarTraffic(val from: Float, val to: Float, val kind: Kind) {
    /** The names and the order of the phone's (lib/traffic/traffic_stretch.dart). */
    enum class Kind { WORKS, SLOW, STANDING, CLOSED }

    companion object {
        fun of(all: DoubleArray) = List(all.size / 3) {
            CarTraffic(all[it * 3].toFloat(), all[it * 3 + 1].toFloat(), Kind.entries[all[it * 3 + 2].toInt().coerceIn(0, 3)])
        }
    }
}

/** Another way there: it turns off [fork] metres along the road, and [label] is what it takes. */
class CarWay(val line: DoubleArray, val fork: Double, val label: String) {
    companion object {
        fun of(m: Map<*, *>) = CarWay(
            m["line"] as DoubleArray,
            (m["fork"] as Number).toDouble(),
            m["label"] as String,
        )
    }
}

/** How directions are told, as lib/voice/cues.dart names it, and as the button says it. */
enum class DriveSound(val title: String) {
    VOICE("Voice"),
    TONES("Sounds"),
    OFF("Silent"),
}

/** The places a trip still calls at, the end last. */
data class CarTrip(
    val places: List<Place>,
    val minutes: Double,
    val distance: String,
    val arrive: String,
    val sound: DriveSound,
    val parking: Parking? = null,
) {
    data class Place(val title: String, val detail: String)

    /** Where the drive can end, before it starts. The first choice is the door. */
    data class Parking(val title: String, val detail: String, val choices: List<Choice>)
    data class Choice(val title: String, val detail: String, val picked: Boolean)

    companion object {
        fun of(m: Map<*, *>) = CarTrip(
            (m["places"] as List<*>).map {
                val place = it as Map<*, *>
                Place(place["title"] as String, place["detail"] as String)
            },
            (m["minutes"] as Number).toDouble(),
            m["distance"] as String,
            m["arrive"] as String,
            DriveSound.entries.firstOrNull { it.name.lowercase() == m["sound"] } ?: DriveSound.VOICE,
            (m["parking"] as Map<*, *>?)?.let { p ->
                Parking(
                    p["title"] as String,
                    p["detail"] as String,
                    (p["choices"] as List<*>).map {
                        val choice = it as Map<*, *>
                        Choice(choice["title"] as String, choice["detail"] as String, choice["picked"] as Boolean)
                    },
                )
            },
        )
    }
}

/** A hazard's ground, its cloud now, and where the cloud is in an hour. */
class CarHazard(
    val id: String,
    /** What kind it is, for its picture and colour: see [HazardSigns]. */
    val kind: String,
    val label: String,
    val confirmed: Boolean,
    /** What you reported, if this is yours to take back. */
    val mine: String?,
    val lat: Double,
    val lon: Double,
    val radius: Double,
    val cloud: DoubleArray,
    val soon: DoubleArray,
) {
    companion object {
        fun of(m: Map<*, *>) = CarHazard(
            id = m["id"] as String,
            kind = m["kind"] as String,
            label = m["label"] as String,
            confirmed = m["confirmed"] as Boolean,
            mine = m["mine"] as String?,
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

/** The rivers and lakes around you: shores to fill, and rivers drawn as a line. And the parks and woods. */
class CarWater(val areas: CarLines, val lines: CarLines, val green: CarLines?) {
    companion object {
        fun of(m: Map<*, *>) = CarWater(CarLines.of(m["areas"]), CarLines.of(m["lines"]), m["green"]?.let(CarLines::of))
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
