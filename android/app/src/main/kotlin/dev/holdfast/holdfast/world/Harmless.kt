package dev.holdfast.holdfast.world

import android.util.Log

/**
 * Does [work], and only writes down what goes wrong in it. The widget lives
 * in the app's process, where directions may be running or the car's screen
 * is drawn: a globe that can't be shown must never end those.
 */
internal inline fun harmless(what: String, work: () -> Unit) {
    try {
        work()
    } catch (e: Exception) {
        Log.e("WorldWatch", "Failed: $what", e)
    } catch (e: OutOfMemoryError) {
        Log.e("WorldWatch", "No memory: $what", e)
    }
}
