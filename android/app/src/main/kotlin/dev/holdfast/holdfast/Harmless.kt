package dev.holdfast.holdfast

import android.util.Log

/**
 * Does [work], and only writes down what goes wrong in it. The widget and the
 * reminders live in the app's process, where directions may be running or the
 * car's screen is drawn: a globe that can't be shown, or a calendar that can't
 * be read, must never end those.
 */
internal inline fun harmless(what: String, work: () -> Unit) {
    try {
        work()
    } catch (e: Exception) {
        Log.e("Holdfast", "Failed: $what", e)
    } catch (e: OutOfMemoryError) {
        Log.e("Holdfast", "No memory: $what", e)
    }
}
