package dev.holdfast.holdfast.home

import android.app.Application
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView
import dev.holdfast.holdfast.R
import dev.holdfast.holdfast.world.WorldStore
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

/** Builds both widgets for real, and leaves pictures of them in build/shortcut-*.png to be looked at. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class, qualifiers = "w412dp-h915dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ShortcutsTest {
    private val context = RuntimeEnvironment.getApplication()

    /** The app's own: test/links/home_widgets_test.dart sees to that. */
    private val buttons = JSONObject(checkNotNull(javaClass.getResource("/home/buttons.json")).readText())
    private val report = words("report")
    private val nearest = words("nearest")

    private fun words(key: String) = buttons.getJSONArray(key).let { all -> List(all.length(), all::getString) }

    private fun keep(look: String = "dark", report: List<String> = this.report) =
        WorldStore(context).keep(mapOf("look" to look, "report" to report, "nearest" to nearest))

    private fun view(which: Shortcuts, width: Int, height: Int): View {
        val screen = context.resources.displayMetrics.density
        val view = ShortcutFace(context, which).forSize(width.toFloat(), height.toFloat()).apply(context, FrameLayout(context))
        fun exactly(size: Int) = View.MeasureSpec.makeMeasureSpec((size * screen).toInt(), View.MeasureSpec.EXACTLY)
        view.measure(exactly(width), exactly(height))
        view.layout(0, 0, view.measuredWidth, view.measuredHeight)
        return view
    }

    private fun picture(name: String, view: View): Bitmap {
        val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        view.draw(Canvas(bitmap))
        File("../../build/shortcut-$name.png").apply { parentFile!!.mkdirs() }.outputStream().use {
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        return bitmap
    }

    private fun all(view: View, id: Int): List<View> = buildList {
        if (view.id == id) add(view)
        if (view is ViewGroup) for (i in 0 until view.childCount) addAll(all(view.getChildAt(i), id))
    }

    @Test
    fun `every size and look has its buttons, large enough for a finger`() {
        for (look in listOf("light", "dark", "nightVision")) {
            keep(look)
            for (which in Shortcuts.entries) {
                for ((name, width, height, count) in listOf(
                    Size("small", 160, 160, 4), Size("strip", 340, 100, 4), Size("wide", 340, 170, 8), Size("large", 340, 340, 16),
                )) {
                    val view = view(which, width, height)
                    val buttons = all(view, R.id.shortcut_button)
                    assertEquals("$which $name", minOf(count, if (which == Shortcuts.NEAREST) 9 else 16), buttons.size)
                    for (button in buttons) {
                        assertTrue("$which $name ${button.height}", button.height >= 48 * context.resources.displayMetrics.density)
                    }
                    picture("$look-${which.key}-$name", view)
                }
            }
        }
    }

    private data class Size(val name: String, val width: Int, val height: Int, val buttons: Int)

    @Test
    fun `night vision has only reds`() {
        keep("nightVision")
        for (which in Shortcuts.entries) {
            val shown = picture("night-check-${which.key}", view(which, 340, 170))
            for (x in 0 until shown.width step 3) for (y in 0 until shown.height step 3) {
                val at = shown.getPixel(x, y)
                assertTrue("$which at $x,$y", Color.green(at) <= Color.red(at) / 2 + 2 && Color.blue(at) <= Color.red(at) / 2 + 2)
            }
        }
    }

    @Test
    fun `no word is cut off, at any size and with large letters`() {
        for (letters in listOf(1f, 1.3f)) {
            RuntimeEnvironment.setFontScale(letters)
            keep()
            for (which in Shortcuts.entries) for ((width, height) in listOf(160 to 160, 280 to 110, 340 to 170, 340 to 340)) {
                val view = view(which, width, height)
                if (letters > 1) picture("letters-${which.key}-$width-$height", view)
                for (word in all(view, R.id.shortcut_word)) {
                    val lines = (word as TextView).layout
                    assertEquals("$letters $width: ${word.text}", 0, (0 until lines.lineCount).sumOf(lines::getEllipsisCount))
                    assertTrue(word.height > 0 && word.bottom <= (word.parent as View).height)
                }
            }
        }
    }

    @Test
    fun `a press says which button it was, and nothing else opens anything`() {
        keep()
        val pressed = all(view(Shortcuts.NEAREST, 340, 170), R.id.shortcut_button).map { button ->
            assertTrue(button.performClick())
            ShortcutWidget.pressed(shadowOf(context).nextStartedActivity)
        }
        assertEquals(nearest.take(8).map { mapOf("what" to "nearest", "kind" to it.substringBefore('=')) }, pressed)
        assertNull(ShortcutWidget.pressed(Intent(Intent.ACTION_MAIN)))
        assertNull(ShortcutWidget.pressed(Intent(ShortcutWidget.OPEN)))
    }

    @Test
    fun `before the app was ever opened it says to open it`() {
        val view = view(Shortcuts.REPORT, 340, 170)
        assertEquals(context.getString(R.string.shortcut_first), view.findViewById<TextView>(R.id.shortcut_title).text.toString())
        assertTrue(all(view, R.id.shortcut_button).isEmpty())
        assertTrue(view.findViewById<View>(R.id.shortcut_root).performClick())
        assertNotNull(shadowOf(context).nextStartedActivity)
        picture("first", view)
    }

    @Test
    fun `a kind without a picture still has its word`() {
        keep(report = listOf("somethingNew=Something new"))
        val word = all(view(Shortcuts.REPORT, 340, 170), R.id.shortcut_word).single() as TextView
        assertEquals("Something new", word.text.toString())
    }
}
