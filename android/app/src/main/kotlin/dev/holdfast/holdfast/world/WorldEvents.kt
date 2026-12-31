package dev.holdfast.holdfast.world

import org.json.JSONObject
import java.time.Instant
import java.time.ZoneOffset
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToLong

/**
 * One large hazard somewhere in the world, with the words for it.
 *
 * The app has all of this in lib/centre/world_event.dart. The widget needs it
 * while the app isn't running, and starting the whole app every half hour to
 * write four lines would cost more battery and memory than the widget is
 * worth. test/centre/world_widget_test.dart and WorldEventsTest hold the two
 * together: from the same answer of the server, both have to come to the same
 * events, words and order.
 */
open class WorldEvent(
    val id: String,
    val kind: String,
    val name: String,
    val lat: Double,
    val lon: Double,
    val level: Int,
    val from: Instant,
    /** The last word on it. */
    val at: Instant,
    val till: Instant?,
    val facts: JSONObject,
) {
    open val count get() = 1

    protected fun number(fact: String): Double? = (facts.opt(fact) as? Number)?.toDouble()
    private fun text(fact: String): String? = facts.opt(fact) as? String

    val hectares get() = number("hectares")
    val magnitude get() = number("magnitude")

    /** The year it began, of a volcano that has been erupting for months or years. */
    val sinceYear get() = number("sinceYear")?.toInt()

    /** How many official weather alerts it stands for. */
    private val alerts get() = number("alerts")?.toInt() ?: 0

    /** 1 to 5, NOAA's G scale. 0 for what isn't on it. */
    val solarLevel get() = (number("g")?.toInt() ?: 0).takeIf { it in 1..5 } ?: 0

    fun showsAt(time: Instant) = !from.isAfter(time) && (till == null || till.isAfter(time))

    /** The small earthquakes there are a dozen of every day. */
    val isMinor get() = kind == "quake" && level == 1

    open val title: String
        get() = when (kind) {
            "tsunami" -> when (val state = text("state")) {
                "warning", "threat", "advisory", "watch" -> "Tsunami $state, $name"
                else -> "Possible tsunami, $name"
            }
            "nuclear" -> listOf(text("what") ?: "Nuclear power station in trouble", name).filter { it.isNotEmpty() }.joinToString()
            "quake" -> "Magnitude ${magnitude?.let(::oneDecimal) ?: "unknown"}"
            "eruption" -> name.ifEmpty { "A volcano" }
            "iceberg" -> "Iceberg $name".trim()
            "storm" -> "Cyclone $name".trim()
            "flood" -> if (alerts > 0) alertsTitle else place("Flood")
            "weather" -> alertsTitle
            "drought" -> place("Drought")
            "fire" -> place("Large fire")
            "outage" -> place("Internet outage")
            "solar" -> if (solarLevel == 0) "Solar storm" else "${STORM_WORDS[solarLevel - 1]} solar storm (G$solarLevel)"
            else -> name
        }

    /** What is known about it, in a line. */
    open val detail: String
        get() = when (kind) {
            "quake" -> listOfNotNull(name, number("depthKm")?.let { "${it.roundToLong()} km deep" }).joinToString()
            "eruption" -> sinceYear?.let { since ->
                "Erupting on and off ${if (since < 1800) "for centuries" else "since $since"}"
            } ?: listOfNotNull(
                number("ashTopM")?.let { top ->
                    "Ash up to ${oneDecimal(top / 1000)} km" + (COMPASS[text("ashMoves")]?.let { ", drifting $it" } ?: "")
                },
                text("alert")?.let { "USGS alert level $it" },
            ).joinToString(". ").ifEmpty { "Erupting" }
            "iceberg" -> {
                val long = number("longKm")
                val wide = number("wideKm")
                listOfNotNull(
                    if (long != null && wide != null) "${long.roundToLong()} by ${wide.roundToLong()} km" else null,
                    number("areaKm2")?.let { "${withCommas(it)} km² of ice" },
                ).joinToString().ifEmpty { "Large enough to have a name" }
            }
            "storm" -> {
                val wind = number("windKmh") ?: 0.0
                listOfNotNull(
                    if (wind > 0) "Winds up to ${wind.roundToLong()} km/h" else "Tropical cyclone",
                    text("near")?.takeIf { it.isNotEmpty() }?.let { "near $it" },
                ).joinToString()
            }
            "flood" -> if (alerts > 0) alertsDetail else "Flooding reported"
            "weather" -> alertsDetail
            "nuclear" -> listOfNotNull(
                text("area")?.takeIf { it.isNotEmpty() }?.let { "For $it" } ?: "An official warning",
                until?.let { "until $it, or longer" },
            ).joinToString()
            "drought" -> {
                val area = number("areaKm2") ?: 0.0
                val places = name.split(", ")
                listOfNotNull(
                    if (area > 0) "${withCommas(area)} km² affected" else null,
                    if (places.size > 2) "including ${places.take(3).joinToString()}" else null,
                ).joinToString().ifEmpty { "Crops and water affected" }
            }
            "fire" -> hectares?.takeIf { it != 0.0 }?.let { "${withCommas(it)} hectares burnt" } ?: "Burning"
            "outage" -> number("left")?.let { "Only ${it.roundToLong()}% of its usual networks can be reached" }
                ?: "Much of it can’t be reached"
            "tsunami" -> listOfNotNull(
                magnitude?.let { "After a magnitude ${oneDecimal(it)} earthquake" },
                text("says")?.removeSuffix(".") ?: when (text("state")) {
                    "open" -> "The warning centre is still working out whether there is one"
                    "watch" -> "The warning centre says one may come"
                    else -> "Dangerous waves are possible on coasts nearby"
                },
            ).joinToString(". ")
            "solar" -> when (solarLevel) {
                4, 5 -> "Power cuts are possible, and GPS and radio can fail"
                3 -> "Lights may flicker, and GPS and radio may be less reliable"
                else -> "Northern and southern lights, further from the poles than usual"
            }
            else -> ""
        }

    private fun place(what: String): String {
        val places = name.split(", ")
        return when {
            name.isEmpty() -> what
            places.size > 2 -> "$what across ${places.size} countries"
            else -> "$what in ${places.joinToString(" and ")}"
        }
    }

    private val alertsTitle: String
        get() {
            val places = name.split(", ").filter { it.isNotEmpty() }
            val where = when (places.size) {
                0 -> ""
                1 -> ", ${places[0]}"
                2 -> ", ${places[0]} and ${places[1]}"
                else -> ", ${places[0]} and ${places.size - 1} more"
            }
            val what = text("what") ?: "Weather alert"
            return "$what${if (alerts < 2) "" else if (what.endsWith("ch")) "es" else "s"}$where" // watches, warnings
        }

    /** When a warning runs out: "27 Dec 07:00 UTC". */
    private val until: String?
        get() = text("until")?.let(::instant)?.let {
            val clock = it.atOffset(ZoneOffset.UTC)
            "${dayAndMonth(it)} ${String.format(Locale.ROOT, "%02d:%02d", clock.hour, clock.minute)} UTC"
        }

    private val alertsDetail: String
        get() {
            val places = name.split(", ")
            return listOfNotNull(
                if (alerts < 2) "One official alert" else "$alerts official alerts",
                until?.let { "${if (alerts < 2) "" else "the last "}until $it" },
                if (places.size > 2) "for ${places.dropLast(1).joinToString()} and ${places.last()}" else null,
            ).joinToString()
        }

    /** How much it asks for attention: the strong and the recent first. */
    open fun rank(now: Instant): Double = when (kind) {
        "quake" -> {
            val minutes = max(0, (now.toEpochMilli() - from.toEpochMilli()) / 60_000)
            (magnitude ?: 0.0) * 13 + (level - 1) * 4 - minutes / 1440.0 * 8
        }
        "tsunami" -> 85.0 + level * 12
        "nuclear" -> 80.0 + level * 12
        "storm" -> 70.0 + level * 8
        "eruption" -> if (sinceYear != null) 36.0 else 50.0 + level * 10
        "drought" -> 40.0 + level * 5
        "flood" -> (if (alerts > 0) 26.0 else 35.0) + level * 12
        "outage" -> 44.0 + level * 12
        "fire" -> 38.0 + level * 6
        "weather" -> 30.0 + level * 9 + min(6.0, alerts / 8.0)
        "solar" -> 34.0 + level * 12
        "iceberg" -> 8.0 + level * 4
        else -> 0.0
    }

    companion object {
        /** What the app knows, in the order it starts in. */
        val KINDS = listOf(
            "quake", "eruption", "tsunami", "nuclear", "storm", "flood", "fire", "drought", "outage", "weather", "iceberg", "solar",
            "people",
        )
        private val STORM_WORDS = listOf("Minor", "Moderate", "Strong", "Severe", "Extreme")
        private val COMPASS = mapOf(
            "N" to "north", "NNE" to "north-east", "NE" to "north-east", "ENE" to "north-east",
            "E" to "east", "ESE" to "south-east", "SE" to "south-east", "SSE" to "south-east",
            "S" to "south", "SSW" to "south-west", "SW" to "south-west", "WSW" to "south-west",
            "W" to "west", "WNW" to "north-west", "NW" to "north-west", "NNW" to "north-west",
        )

        /** Null for one this app can't read. */
        fun read(json: JSONObject): WorldEvent? {
            val kind = json.optString("kind").takeIf { it in KINDS && it != "people" } ?: return null
            val lat = json.optDouble("lat")
            val lon = json.optDouble("lon")
            // Not a number fails both.
            if (!(abs(lat) <= 90 && abs(lon) <= 180)) return null
            return WorldEvent(
                id = json.optString("id").ifEmpty { return null },
                kind = kind,
                name = json.optString("name"),
                lat = lat,
                lon = lon,
                level = json.optInt("level", 1).coerceIn(1, 3),
                from = instant(json.optString("from")) ?: return null,
                at = instant(json.optString("at")) ?: return null,
                till = if (json.isNull("till")) null else instant(json.optString("till")),
                facts = json.optJSONObject("facts") ?: JSONObject(),
            )
        }
    }
}

/** Fires close enough together to be one mark on a globe. */
private class FireGroup(fires: List<WorldEvent>, id: String, val countries: String, lat: Double, lon: Double) :
    WorldEvent(
        id = id,
        kind = "fire",
        name = countries,
        lat = lat,
        lon = lon,
        level = if (fires.size > 9) 2 else fires.maxOf { it.level },
        from = fires.minOf { it.from },
        at = fires.maxOf { it.at },
        till = null,
        facts = JSONObject().put("hectares", fires.sumOf { it.hectares ?: 0.0 }),
    ) {
    override val count = fires.size
    override val title get() = "$count large fires"
    override val detail
        get() = listOfNotNull(
            countries.ifEmpty { null },
            hectares?.takeIf { it > 0 }?.let { "${withCommas(it)} hectares burnt" },
        ).joinToString()

    override fun rank(now: Instant) = 38.0 + min(28, count)

    companion object {
        /** How close, in degrees. */
        private const val NEAR = 6.0

        /** Puts the fires into groups, the thickest first. */
        fun of(fires: List<WorldEvent>, now: Instant): List<WorldEvent> {
            val left = LinkedHashSet(fires)
            val near = fires.associateWithTo(HashMap()) { a ->
                fires.filter { abs(a.lat - it.lat) < NEAR && abs(lonFrom(a.lon, it.lon)) < NEAR }
            }
            val groups = mutableListOf<WorldEvent>()
            while (left.isNotEmpty()) {
                var best = emptyList<WorldEvent>()
                for (fire in left) {
                    // It can't have more left than it had.
                    if (near.getValue(fire).size <= best.size) continue
                    val here = near.getValue(fire).filter { it in left }
                    near[fire] = here
                    if (here.size > best.size) best = here
                }
                left.removeAll(best.toSet())
                at(best, now)?.let(groups::add)
            }
            return groups
        }

        private fun at(all: List<WorldEvent>, now: Instant): WorldEvent? {
            val on = all.filter { it.showsAt(now) }
            if (on.size < 2) return on.firstOrNull()
            // Each country as often as it has fires, the most first.
            val countries = on.groupingBy { it.name.split(", ").first() }.eachCountTo(LinkedHashMap())
            val most = countries.entries.sortedByDescending { it.value }.take(3).joinToString { it.key }
            val lon = on.first().lon
            return FireGroup(
                fires = on,
                id = "fires:${all.minOf { it.id }}",
                countries = most,
                lat = on.sumOf { it.lat } / on.size,
                lon = lonFrom(lon + on.sumOf { lonFrom(it.lon, lon) } / on.size, 0.0),
            )
        }
    }
}

/** The server's answer: when it was given, and what was going on. */
class WorldPicture(val now: Instant, private val all: List<WorldEvent>) {
    /**
     * What is going on at [time], the most important first. The kinds
     * [without] are left out, and what the person put higher in [order]
     * counts for a little more.
     */
    fun events(time: Instant, without: Set<String> = emptySet(), order: List<String> = emptyList()): List<WorldEvent> {
        val kinds = order.filter { it in WorldEvent.KINDS }.distinct() + WorldEvent.KINDS.filter { it !in order }
        val (fires, others) = all.partition { it.kind == "fire" }
        return (others.filter { it.showsAt(time) } + FireGroup.of(fires, time))
            .filter { it.kind !in without }
            .sortedWith(compareByDescending<WorldEvent> { it.rank(time) + (kinds.size - kinds.indexOf(it.kind)) * 1.5 }.thenBy { it.id })
    }

    companion object {
        /** Null for anything that isn't an answer. */
        fun read(text: String): WorldPicture? = try {
            val json = JSONObject(text)
            val events = json.getJSONArray("events")
            instant(json.getString("now"))?.let { now ->
                WorldPicture(now, (0 until events.length()).mapNotNull { events.optJSONObject(it)?.let(WorldEvent::read) })
            }
        } catch (_: org.json.JSONException) {
            null
        }

        /**
         * The few to look at: the most important, but no more than two of a
         * kind, or a bad week for fires would be all there is.
         */
        fun biggest(events: List<WorldEvent>, most: Int): List<WorldEvent> {
            val had = HashMap<String, Int>()
            return events.filter { !it.isMinor && had.merge(it.kind, 1, Int::plus)!! <= 2 }.take(most)
        }
    }
}

/** [lon] as degrees east or west of [of], -180 to 180. */
internal fun lonFrom(lon: Double, of: Double) = (lon - of + 540).mod(360.0) - 180

private val MONTHS = listOf("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")

/** "23 Dec", by the world's clock. */
internal fun dayAndMonth(at: Instant): String {
    val day = at.atOffset(ZoneOffset.UTC)
    return "${day.dayOfMonth} ${MONTHS[day.monthValue - 1]}"
}

private fun instant(text: String): Instant? = try {
    Instant.parse(text)
} catch (_: java.time.format.DateTimeParseException) {
    null
}

private fun oneDecimal(n: Double) = String.format(Locale.ROOT, "%.1f", n)
private fun withCommas(n: Double) = String.format(Locale.ROOT, "%,d", n.roundToLong())
