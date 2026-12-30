package dev.holdfast.holdfast.car

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.util.Log
import androidx.car.app.CarContext
import androidx.car.app.notification.CarAppExtender
import androidx.car.app.notification.CarPendingIntent
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import dev.holdfast.holdfast.MainActivity
import dev.holdfast.holdfast.R

/**
 * What a trip shows while something else has the car's screen, and the way
 * back to it. A car has no other: its list of apps may well be the only place
 * where Holdfast can be found, and it isn't always in there.
 *
 * On a trip that is the next turn, which the car keeps at its edge. Once
 * another app guides, Holdfast may no longer show turns, and says instead
 * that the trip is waiting.
 */
class CarNotices(private val context: CarContext) {
    private val notices = NotificationManagerCompat.from(context)
    private var shown: Any? = null
    private var waiting = false

    init {
        // Left behind by an app that was stopped in the middle of a trip.
        notices.cancel(TURN)
        notices.cancel(PAUSED)
    }

    /** The next turn; the car asks to be told as it comes closer. */
    fun guiding(now: CarNow) {
        val next = now.next
        val off = now.mode == CarNow.Mode.OFF_ROUTE || next == null
        val title = if (off) "Finding your way back" else next!!.text
        val text = if (off) now.destination else "In ${CarFormat.spoken(next!!.meters)}"
        if (shown == title to text) return
        forget()
        shown = title to text
        show(TURN, notice(title, text, Intent(Intent.ACTION_VIEW), NotificationManagerCompat.IMPORTANCE_LOW)
            .setCategory(NotificationCompat.CATEGORY_NAVIGATION)
            .setOngoing(true))
    }

    /** The trip is over, or no longer ours to guide. */
    fun quiet() {
        if (shown == null) return
        shown = null
        notices.cancel(TURN)
    }

    /** Another app guides now. [destination] is kept, one press away. */
    fun paused(destination: String) {
        waiting = true
        val text = if (destination.isEmpty()) "Tap to go on with Holdfast." else "To $destination. Tap to go on with Holdfast."
        show(PAUSED, notice("Your trip is paused", text, goOn, NotificationManagerCompat.IMPORTANCE_HIGH).setAutoCancel(true))
    }

    fun close() {
        quiet()
        forget()
    }

    private fun forget() {
        if (waiting) notices.cancel(PAUSED)
        waiting = false
    }

    /** [open] is what the car's screen gets; the phone only opens the app. */
    private fun notice(title: String, text: String, open: Intent, importance: Int): NotificationCompat.Builder {
        val car = CarPendingIntent.getCarApp(
            context,
            if (open === goOn) PAUSED else TURN,
            open.setComponent(ComponentName(context, HoldfastCarService::class.java)),
            PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val phone = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_guiding)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(phone)
            .setOnlyAlertOnce(true)
            .extend(CarAppExtender.Builder().setContentTitle(title).setContentText(text).setContentIntent(car).setImportance(importance).build())
    }

    private fun show(id: Int, notice: NotificationCompat.Builder) {
        if (!notices.areNotificationsEnabled()) return
        // Silent on the phone: directions are spoken, and it is in a pocket.
        notices.createNotificationChannel(
            NotificationChannelCompat.Builder(CHANNEL, NotificationManagerCompat.IMPORTANCE_LOW).setName("Trips in the car").build(),
        )
        try {
            notices.notify(id, notice.build())
        } catch (e: SecurityException) {
            Log.w("Holdfast", "No notice in the car", e) // Switched off just now.
        }
    }

    private val goOn = Intent(Intent.ACTION_VIEW, GO_ON)

    companion object {
        /** "Go on with the trip": what a press on [paused] opens Holdfast with. */
        val GO_ON: Uri = Uri.parse("holdfast:go-on")
        const val TURN = 75416
        const val PAUSED = 75417
        private const val CHANNEL = "car_trips"
    }
}
