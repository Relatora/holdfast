package dev.holdfast.holdfast.world

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.widget.RemoteViews

/** The colours of a widget, for light and for dark surroundings. */
internal class Tint(context: Context, val looks: Pair<WorldLook, WorldLook>) {
    /** Whether the launcher can be given both, and takes the one that suits. */
    val both = looks.first != looks.second && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S

    /** Where it can't, the one that suits now. */
    val look =
        if (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES) {
            looks.second
        } else {
            looks.first
        }

    fun color(views: RemoteViews, id: Int, method: String, of: (WorldLook) -> Int) {
        if (both && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            views.setColorInt(id, method, of(looks.first), of(looks.second))
        } else {
            views.setInt(id, method, of(look))
        }
    }
}

/** A widget as [draw] makes it for a width and height in dp, for each size the launcher says it may have. */
internal fun forSizes(options: Bundle, draw: (Float, Float) -> RemoteViews): RemoteViews {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        @Suppress("DEPRECATION")
        val sizes = options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
        if (!sizes.isNullOrEmpty()) return RemoteViews(sizes.associateWith { draw(it.width, it.height) })
    }
    fun size(key: String, other: Int) = options.getInt(key).let { if (it > 0) it else other }.toFloat()
    val narrow = size(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
    val wide = size(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, 250)
    val low = size(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 110)
    val high = size(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 110)
    return RemoteViews(draw(wide, low), draw(narrow, high))
}
