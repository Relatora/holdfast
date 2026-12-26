package dev.holdfast.holdfast.calendar

import android.content.Context
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * The way to one appointment, as the app worked it out: [lat] and [lon] are
 * null when no map on the phone knows the place. The appointment's name isn't
 * in it. It is read from the calendar again when it is needed.
 */
data class Way(
    val key: String,
    val begin: Long,
    val lat: Double?,
    val lon: Double?,
    val minutes: Int,
    val by: String,
    val from: String,
    val workedOut: Long,
    val told: Boolean = false,
) {
    val isKnown get() = lat != null && lon != null

    /** When to be told: a quarter of an hour before it is time to go. */
    val reminder get() = leave - LEAD
    val leave get() = begin - minutes * 60_000L

    companion object {
        const val LEAD = 15 * 60_000L
    }
}

/**
 * What reminders need while the app isn't running. What changes it waits for
 * [LeaveReminder.check], which reads it, thinks, and writes it back.
 */
internal class LeaveStore(context: Context) {
    private val prefs = context.getSharedPreferences("calendar_trips", Context.MODE_PRIVATE)

    /** Off until somebody asks for it. */
    var on: Boolean
        get() = prefs.getBoolean("on", false)
        set(value) = synchronized(LeaveReminder) {
            // Turned off, nothing of the calendar stays behind.
            prefs.edit().apply { if (value) putBoolean("on", true) else clear() }.apply()
        }

    var ways: List<Way>
        get() = try {
            val all = JSONArray(prefs.getString("ways", null) ?: "[]")
            List(all.length()) { i ->
                val way = all.getJSONObject(i)
                Way(
                    key = way.getString("key"),
                    begin = way.getLong("begin"),
                    lat = if (way.isNull("lat")) null else way.getDouble("lat"),
                    lon = if (way.isNull("lon")) null else way.getDouble("lon"),
                    minutes = way.optInt("minutes"),
                    by = way.optString("by"),
                    from = way.optString("from"),
                    workedOut = way.getLong("workedOut"),
                    told = way.optBoolean("told"),
                )
            }
        } catch (_: JSONException) {
            emptyList()
        }
        set(value) = prefs.edit().putString(
            "ways",
            JSONArray(
                value.map {
                    JSONObject().put("key", it.key).put("begin", it.begin).put("lat", it.lat ?: JSONObject.NULL)
                        .put("lon", it.lon ?: JSONObject.NULL).put("minutes", it.minutes).put("by", it.by)
                        .put("from", it.from).put("workedOut", it.workedOut).put("told", it.told)
                },
            ).toString(),
        ).apply()

    /** New answers. Nobody is told twice about the same appointment. */
    fun keep(news: List<Way>) = synchronized(LeaveReminder) {
        if (!on) return@synchronized // Switched off while they were worked out.
        val told = ways.filter { it.told }.map { it.key }.toSet()
        ways = news.map { it.copy(told = it.key in told) }
    }
}
