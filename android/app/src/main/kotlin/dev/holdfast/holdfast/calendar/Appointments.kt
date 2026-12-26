package dev.holdfast.holdfast.calendar

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.provider.CalendarContract.Attendees
import android.provider.CalendarContract.Events
import android.provider.CalendarContract.Instances

/** Something in the phone's calendar that is to happen at a [place]. */
data class Appointment(val id: Long, val title: String, val place: String, val begin: Long) {
    /** Another time or place makes it another one, with a way of its own to work out. */
    val key get() = "$id:$begin:${place.hashCode()}"
}

/** Reads the calendars of this phone, whichever accounts they are from. Nothing of it leaves the phone. */
internal object Appointments {
    /** Tomorrow morning's are worked out tonight, when the phone still has time for it. */
    const val AHEAD = 36 * 60 * 60_000L

    fun mayRead(context: Context) =
        context.checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED

    /** Those that start in the next day and a half, the first one first. */
    fun coming(context: Context, now: Long): List<Appointment> {
        if (!mayRead(context)) return emptyList()
        val span = Instances.CONTENT_URI.buildUpon()
        ContentUris.appendId(span, now)
        ContentUris.appendId(span, now + AHEAD)
        val columns = arrayOf(
            Instances.EVENT_ID, Instances.TITLE, Instances.EVENT_LOCATION, Instances.BEGIN,
            Instances.ALL_DAY, Instances.STATUS, Instances.SELF_ATTENDEE_STATUS,
        )
        // Only calendars that are shown: a hidden one is somebody else's, or put away.
        val found = context.contentResolver.query(
            span.build(), columns, "${Instances.VISIBLE} = 1", null, "${Instances.BEGIN} ASC",
        ) ?: return emptyList()
        return found.use {
            buildList {
                while (it.moveToNext()) {
                    val going = it.getInt(4) == 0 && it.getInt(5) != Events.STATUS_CANCELED &&
                        it.getInt(6) != Attendees.ATTENDEE_STATUS_DECLINED
                    val place = placeIn(it.getString(2))
                    if (!going || place == null || it.getLong(3) <= now) continue
                    add(Appointment(it.getLong(0), it.getString(1).orEmpty().trim(), place, it.getLong(3)))
                }
            }.distinctBy { a -> Triple(a.begin, a.place, a.title) } // The same one in two calendars.
        }
    }

    /** What is in the calendar's box for a place, if it can be one: many hold a link to a call. */
    fun placeIn(text: String?): String? {
        val place = text.orEmpty().trim()
        val isPlace = place.length in 3..300 && place.any(Char::isLetter) && !LINK.containsMatchIn(place)
        return place.takeIf { isPlace }
    }

    private val LINK = Regex("""://|\bwww\.|\b(zoom\.us|meet\.google|teams\.microsoft)\b|^(microsoft teams|zoom|google meet|online|phone call)\b""", RegexOption.IGNORE_CASE)
}
