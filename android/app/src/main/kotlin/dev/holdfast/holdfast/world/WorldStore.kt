package dev.holdfast.holdfast.world

import android.content.Context
import android.util.AtomicFile
import dev.holdfast.holdfast.R
import java.io.File
import java.io.IOException

/**
 * What the widgets have to know while the app isn't running: the last picture
 * of the world, and the settings that count for it. The app hands both over
 * (lib/links/world_widget.dart).
 */
class WorldStore(private val context: Context) {
    private val prefs = context.getSharedPreferences("world_watch", Context.MODE_PRIVATE)
    private val file = AtomicFile(File(context.filesDir, "world_watch.json"))

    val server: String get() = context.getString(R.string.holdfast_server)

    /** False in the app's offline mode, when nothing may use the network. */
    val online get() = prefs.getBoolean("online", true)

    /** Battery saver: one event, and nothing that moves. */
    val calm get() = prefs.getBoolean("calm", false)
    val without: Set<String> get() = names("without").toSet()
    val order: List<String> get() = names("order")

    /** For light and for dark surroundings: the same twice unless the app follows the phone. */
    val looks: Pair<WorldLook, WorldLook>
        get() = when (prefs.getString("look", "system")) {
            "light" -> WorldLook.DAY to WorldLook.DAY
            "dark" -> WorldLook.DUSK to WorldLook.DUSK
            "nightVision" -> WorldLook.NIGHT to WorldLook.NIGHT
            else -> WorldLook.DAY to WorldLook.DUSK
        }

    /** The buttons of the widget called [key]: each one's name, and the word on it. */
    fun buttons(key: String): List<Pair<String, String>> =
        names(key).mapNotNull { text -> text.split('=').takeIf { it.size == 2 }?.let { (name, word) -> name to word } }

    private fun names(key: String) = prefs.getString(key, null).orEmpty().split(',').filter { it.isNotEmpty() }

    /** Whether anything of it is new. */
    fun keep(settings: Map<*, *>): Boolean {
        fun joined(key: String) = (settings[key] as? List<*>).orEmpty().joinToString(",")
        val before = prefs.all
        prefs.edit()
            .putBoolean("online", settings["online"] as? Boolean ?: true)
            .putBoolean("calm", settings["calm"] as? Boolean ?: false)
            .putString("look", settings["look"] as? String ?: "system")
            .putString("without", joined("without"))
            .putString("order", joined("order"))
            .putString("report", joined("report"))
            .putString("nearest", joined("nearest"))
            .apply()
        return prefs.all != before
    }

    /** The last answer of the server as it came; null before the first. */
    fun text(): String? = try {
        synchronized(LOCK) { file.readFully() }.decodeToString()
    } catch (_: IOException) {
        null
    }

    fun picture(): WorldPicture? = text()?.let(WorldPicture::read)

    /** Keeps [text] if it is an answer, and no older than the one there is. */
    fun keep(text: String): Boolean {
        val new = WorldPicture.read(text) ?: return false
        synchronized(LOCK) {
            if (picture()?.now?.isAfter(new.now) == true) return false
            val out = file.startWrite()
            try {
                out.write(text.encodeToByteArray())
                file.finishWrite(out)
            } catch (e: IOException) {
                file.failWrite(out)
                throw e
            }
        }
        return true
    }

    private companion object {
        /** The app and the refresh may both have something new. */
        val LOCK = Any()
    }
}
