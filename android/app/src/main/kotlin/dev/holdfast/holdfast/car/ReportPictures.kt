package dev.holdfast.holdfast.car

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import androidx.car.app.model.CarIcon
import androidx.core.graphics.drawable.IconCompat

/**
 * What can be reported, on the lists: the very pictures that it gets on the
 * map, in colour, so that a glance is enough and you know what to look for
 * afterwards. A car's list can't move, so each scene has its one still moment.
 */
class ReportPictures(private val context: Context) {
    private val scenes = HazardScenes(context)
    private val faces by lazy { RoadSignFaces(appFont(context, "BarlowCondensed-SemiBold")) }

    /** Kept while the page is open: a car asks for a page again and again. */
    private val made = HashMap<Pair<String, CarColors>, CarIcon>()

    /** The picture of [name], a kind of hazard or a road sign. */
    fun of(name: String, colors: CarColors): CarIcon = made.getOrPut(name to colors) { draw(name, colors) }

    private fun draw(name: String, colors: CarColors): CarIcon {
        val sign = RoadSign.named(name)
        val still = if (sign == null) scenes.still(name) else null
        if (sign == null && still == null) return CarIcons.Signs(colors).sign(name, orElse = "hazard")
        val bitmap = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val middle = SIZE / 2f
        if (still != null) {
            val rim = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = HazardSigns.rim(colors) }
            canvas.drawCircle(middle, middle, middle, rim)
            scenes.draw(canvas, still, middle, middle, middle * 0.94f, night = colors === CarTheme.nightVision)
        } else {
            faces.draw(canvas, sign!!, middle, middle, SIZE / 46f, colors)
        }
        return CarIcon.Builder(IconCompat.createWithBitmap(bitmap)).build()
    }

    private companion object {
        const val SIZE = 128
    }
}
