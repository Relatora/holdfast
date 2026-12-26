package dev.holdfast.holdfast.world

import android.Manifest
import android.app.Application
import android.app.job.JobScheduler
import android.appwidget.AppWidgetManager
import android.content.ContextWrapper
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import android.widget.ViewFlipper
import dev.holdfast.holdfast.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.net.ServerSocket
import java.time.Duration
import java.time.Instant
import java.time.ZoneOffset
import kotlin.concurrent.thread

/** Builds the widget for real, and leaves pictures of it in build/widget-*.png to be looked at. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class, qualifiers = "w412dp-h915dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class WorldWatchTest {
    private val context = RuntimeEnvironment.getApplication()
    private val store = WorldStore(context)
    private val text = checkNotNull(javaClass.getResource("/world/picture.json")).readText()
    private val now: Instant = checkNotNull(WorldPicture.read(text)).now

    private fun set(vararg settings: Pair<String, Any>) = store.keep(mapOf(*settings))

    private fun face(later: Duration = Duration.ofMinutes(12), still: Boolean = false) =
        WorldFace(context, store, now + later, ZoneOffset.UTC, still)

    private fun view(face: WorldFace, width: Int, height: Int): View {
        val screen = context.resources.displayMetrics.density
        val parent = FrameLayout(context)
        val view = face.forSize(width.toFloat(), height.toFloat()).apply(context, parent)
        layOut(view, (width * screen).toInt(), (height * screen).toInt())
        return view
    }

    private fun layOut(view: View, width: Int, height: Int) {
        fun exactly(size: Int) = View.MeasureSpec.makeMeasureSpec(size, View.MeasureSpec.EXACTLY)
        view.measure(exactly(width), exactly(height))
        view.layout(0, 0, width, height)
    }

    private fun save(name: String, view: View) {
        val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        view.draw(Canvas(bitmap))
        File("../../build/widget-$name.png").apply { parentFile!!.mkdirs() }.outputStream().use {
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
        }
    }

    private fun words(view: View, id: Int) = view.findViewById<TextView>(id).text.toString()

    @Test
    fun `shows each of the biggest, in every size and look`() {
        store.keep(text)
        for (look in listOf("light", "dark", "nightVision")) {
            set("look" to look)
            val face = face()
            for ((name, width, height) in listOf(Triple("small", 160, 170), Triple("wide", 340, 160), Triple("large", 340, 400))) {
                val view = view(face, width, height)
                val pages = view.findViewById<ViewFlipper>(R.id.world_pages)
                assertEquals(5, pages.childCount)
                assertEquals(face.events[0].title, words(view, R.id.world_title))
                assertEquals("Checked", words(view, R.id.world_checked).substringBefore(' '))
                for (page in 0 until if (name == "wide") 5 else 1) {
                    pages.displayedChild = page
                    layOut(view, view.width, view.height)
                    save("$look-$name-$page", view)
                }
            }
        }
    }

    @Test
    fun `battery saver leaves one that doesn't move`() {
        store.keep(text)
        val pages = view(face(still = true), 340, 160).findViewById<ViewFlipper>(R.id.world_pages)
        assertEquals(1, pages.childCount)
    }

    @Test
    fun `says how old it is, and why`() {
        assertEquals("Not checked yet", face().checked())
        store.keep(text)
        assertTrue(face().checked().startsWith("Checked "))
        assertTrue(face(Duration.ofHours(5)).checked().startsWith("Last checked "))
        set("online" to false)
        assertTrue(face().checked().startsWith("Offline mode. Last checked "))
        // The time is what must not be cut off, however little room there is.
        RuntimeEnvironment.setFontScale(1.3f)
        val small = view(face(Duration.ofDays(1)), 160, 160)
        save("small-offline", small)
        val line = small.findViewById<TextView>(R.id.world_checked)
        assertTrue(line.text.startsWith("Offline, as of "))
        assertEquals("cut off: ${line.text}", 0, line.layout.run { (0 until lineCount).sumOf(::getEllipsisCount) })
        RuntimeEnvironment.setFontScale(1f)
        val view = view(face(), 340, 160)
        assertEquals(face().events[0].title, words(view, R.id.world_title))
    }

    @Test
    fun `nothing yet, and nothing watched, are said as they are`() {
        val empty = view(face(), 340, 160)
        assertEquals("World watch", words(empty, R.id.world_title))
        assertEquals("Waiting for the first check", words(empty, R.id.world_detail))
        save("empty", empty)
        store.keep(text)
        set("without" to WorldEvent.KINDS)
        assertEquals("Nothing large to show", words(view(face(), 340, 160), R.id.world_title))
    }

    /** Without it Android refuses the job, and the app dies of that. The stand-in here doesn't mind. */
    @Test
    fun `may wait for a network`() {
        val asked = context.packageManager
            .getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS).requestedPermissions.orEmpty()
        assertTrue(Manifest.permission.ACCESS_NETWORK_STATE in asked)
        WorldRefresh.start(context)
        WorldRefresh.start(context)
        val jobs = context.getSystemService(JobScheduler::class.java)
        assertEquals(2, jobs.allPendingJobs.size)
        WorldRefresh.stop(context)
        assertTrue(jobs.allPendingJobs.isEmpty())
    }

    /** Directions may be running in the same process. */
    @Test
    fun `an Android that refuses everything doesn't end the app`() {
        val refusing = object : ContextWrapper(context) {
            override fun getSystemService(name: String): Any? = throw SecurityException(name)
        }
        WorldRefresh.start(refusing)
        WorldRefresh.stop(refusing)
        WorldWatch.draw(refusing)
        WorldWatch().onUpdate(refusing, AppWidgetManager.getInstance(context), intArrayOf(1))
    }

    /** Hotel Wi-Fi answers every question with its own page. */
    @Test
    fun `an answer that isn't one changes nothing`() {
        store.keep(text)
        for (answer in listOf("<html>Welcome to our Wi-Fi</html>", "", "{\"events\": 7}", "[]", "{\"now\": \"soon\"}")) {
            ServerSocket(0).use { server ->
                thread {
                    server.accept().use {
                        it.getInputStream().bufferedReader().run { while (!readLine().isNullOrEmpty()) Unit }
                        it.getOutputStream().write(
                            "HTTP/1.1 200 OK\r\nContent-Length: ${answer.length}\r\nConnection: close\r\n\r\n$answer".toByteArray(),
                        )
                    }
                }
                WorldRefresh.fetch(context, "http://127.0.0.1:${server.localPort}")
            }
            assertEquals(answer, text, store.text())
        }
        // Nobody there at all.
        WorldRefresh.fetch(context, "http://127.0.0.1:1")
        assertEquals(text, store.text())
    }

    @Test
    fun `keeps the newer picture, and only pictures`() {
        assertTrue(store.keep(text))
        assertFalse(store.keep("<html>Sign in to the hotel's network</html>"))
        val older = text.replaceFirst(Regex("\"now\": \"2026"), "\"now\": \"2025")
        assertFalse(store.keep(older))
        assertEquals(now, store.picture()!!.now)
    }
}
