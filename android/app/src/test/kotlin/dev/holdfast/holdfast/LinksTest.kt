package dev.holdfast.holdfast

import android.content.Intent
import android.net.Uri
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** What the manifest tells the assistant that Holdfast can do. It asks before it sends anything. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = android.app.Application::class)
class LinksTest {
    private fun takes(action: String, link: String): Boolean {
        val app = RuntimeEnvironment.getApplication()
        val intent = Intent(action, Uri.parse(link)).setPackage(app.packageName)
        return app.packageManager.queryIntentActivities(intent, 0).isNotEmpty()
    }

    @Test
    fun `takes places and wishes, with and without a connection`() {
        val taken = listOf("geo:0,0?q=pharmacy", "geo.action:?act=mute").flatMap { listOf(it, it.replaceFirst(":", ".offline:")) }
        for (link in taken) assertEquals(link, true, takes(Intent.ACTION_VIEW, link))
        for (link in listOf("geo:45,-75", "geo.offline:45,-75")) {
            assertEquals(link, true, takes("androidx.car.app.action.NAVIGATE", link))
        }
        assertEquals(false, takes(Intent.ACTION_VIEW, "https://example.com"))
    }
}
