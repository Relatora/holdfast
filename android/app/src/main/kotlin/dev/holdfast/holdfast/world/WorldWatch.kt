package dev.holdfast.holdfast.world

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.text.format.DateFormat
import android.util.SizeF
import android.widget.RemoteViews
import dev.holdfast.holdfast.MainActivity
import dev.holdfast.holdfast.R
import dev.holdfast.holdfast.harmless
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.concurrent.thread
import kotlin.math.min
import kotlin.math.sqrt

/**
 * World watch, on the home screen: the globe turning to each of the biggest
 * events in turn.
 *
 * For looking at only. It is refreshed every half hour at best, so it says
 * when it last was, never that all is clear, and nothing in it is about where
 * the person is: others see a home screen too.
 */
class WorldWatch : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        // Also comes after a restart, which ends all waiting jobs.
        WorldRefresh.start(context)
        drawLater(context)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) =
        drawLater(context)

    override fun onDisabled(context: Context) = WorldRefresh.stop(context)

    private fun drawLater(context: Context) {
        val pending = goAsync()
        thread(name = "world-watch") {
            try {
                draw(context)
            } finally {
                pending?.finish()
            }
        }
    }

    companion object {
        /** What a tap on an event opens the app with, for MainActivity. */
        const val EVENT = "dev.holdfast.holdfast.WORLD_EVENT"

        private fun ids(context: Context) = AppWidgetManager.getInstance(context)
            .getAppWidgetIds(ComponentName(context, WorldWatch::class.java))

        fun isThere(context: Context) = ids(context).isNotEmpty()

        /** Draws every one there is from what is known. Not on the main thread. */
        fun draw(context: Context) = harmless("drawing the widget") {
            val manager = AppWidgetManager.getInstance(context)
            val ids = ids(context)
            if (ids.isEmpty()) return@harmless
            val face = WorldFace.of(context)
            for (id in ids) manager.updateAppWidget(id, face.forSizes(manager.getAppWidgetOptions(id)))
        }
    }
}

/** Everything the widget shows at one moment, for any size of it. */
internal class WorldFace(
    private val context: Context,
    private val store: WorldStore,
    private val now: Instant,
    private val zone: ZoneId,
    still: Boolean,
) {
    private val picture = store.picture()
    private val all = picture?.events(now, store.without, store.order).orEmpty()

    /** The ones it turns to. */
    val events = WorldPicture.biggest(all, if (still) 1 else PAGES)

    /** The rest of the list, below them when there is room. */
    private val rows = WorldPicture.biggest(all, PAGES)

    private val looks = store.looks
    private val both = looks.first != looks.second && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S

    /** Where the launcher can't choose between two, the one that suits now. */
    private val look =
        if (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES) {
            looks.second
        } else {
            looks.first
        }

    private val globe = WorldGlobe(WorldOutline.read(context), ::icon)

    /** Each page's globe, for light and for dark surroundings. */
    private val globes: List<Pair<Bitmap, Bitmap>> by lazy {
        val pages = events.ifEmpty { listOf(null) }
        val pixels = pixels(pages.size * if (both) 2 else 1)
        pages.map { on ->
            val shown = globe.draw(pixels, if (both) looks.first else look, now, all, on)
            shown to if (both) globe.draw(pixels, looks.second, now, all, on) else shown
        }
    }

    /** As sharp as the screen, but within half of what Android lets one widget have. */
    private fun pixels(globes: Int): Int {
        val screen = context.resources.displayMetrics
        val room = 1.5 * screen.widthPixels * screen.heightPixels / 2 / globes
        return min(190 * screen.density, sqrt(room).toFloat()).toInt().coerceAtLeast(64)
    }

    fun forSizes(options: Bundle): RemoteViews {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            @Suppress("DEPRECATION")
            val sizes = options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
            if (!sizes.isNullOrEmpty()) return RemoteViews(sizes.associateWith { forSize(it.width, it.height) })
        }
        fun size(key: String, other: Int) = options.getInt(key).let { if (it > 0) it else other }.toFloat()
        val narrow = size(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
        val wide = size(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, 250)
        val low = size(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 110)
        val high = size(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 110)
        return RemoteViews(forSize(wide, low), forSize(narrow, high))
    }

    /** For a widget of [width] by [height], in dp. */
    fun forSize(width: Float, height: Float): RemoteViews {
        val large = width >= 220 && height >= 260
        val wide = large || width >= 220
        val views = RemoteViews(
            context.packageName,
            if (large) R.layout.world_large else if (wide) R.layout.world_wide else R.layout.world_small,
        )
        color(views, R.id.world_card, "setColorFilter") { it.card }
        views.removeAllViews(R.id.world_pages)
        for ((i, pictures) in globes.withIndex()) views.addView(R.id.world_pages, page(events.getOrNull(i), pictures, wide))
        if (large) {
            views.removeAllViews(R.id.world_rows)
            // A globe of at least 130, and as many rows as fit under it.
            val room = ((height - 24 - 18 - 130) / 40).toInt()
            for (event in rows.take(room)) views.addView(R.id.world_rows, row(event))
        }
        views.setTextViewText(R.id.world_checked, checked(short = !wide))
        color(views, R.id.world_checked, "setTextColor") { it.quiet }
        return views
    }

    private fun page(event: WorldEvent?, globe: Pair<Bitmap, Bitmap>, wide: Boolean): RemoteViews {
        val page = RemoteViews(context.packageName, if (wide) R.layout.world_page_wide else R.layout.world_page_small)
        if (both && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            page.setIcon(
                R.id.world_globe, "setImageIcon", Icon.createWithBitmap(globe.first), Icon.createWithBitmap(globe.second),
            )
        } else {
            page.setImageViewBitmap(R.id.world_globe, globe.first)
        }
        val title = event?.let(::headline) ?: if (picture == null) "World watch" else "Nothing large to show"
        page.setTextViewText(R.id.world_title, title)
        color(page, R.id.world_title, "setTextColor") { it.ink }
        val detail = event?.detail ?: when {
            picture != null -> "Of what Holdfast watches"
            store.online -> "Waiting for the first check"
            else -> "Holdfast is in offline mode"
        }
        if (wide) {
            page.setTextViewText(R.id.world_detail, detail)
            color(page, R.id.world_detail, "setTextColor") { it.quiet }
            // Using RIPE's data means naming RIPE wherever it shows. Its logo
            // is on the page behind this one.
            val credit = if (event?.kind == "outage") ". RIPE NCC" else ""
            page.setTextViewText(R.id.world_when, event?.let(::since).orEmpty() + credit)
            color(page, R.id.world_when, "setTextColor") { it.quiet }
        }
        page.setContentDescription(R.id.world_page, listOfNotNull(title, detail, event?.let(::since)).joinToString(". "))
        page.setOnClickPendingIntent(R.id.world_page, open(event))
        return page
    }

    private fun row(event: WorldEvent) = RemoteViews(context.packageName, R.layout.world_row).apply {
        setImageViewResource(R.id.world_icon, iconOf(event.kind))
        color(this, R.id.world_icon, "setColorFilter") { it.colorOf(event.kind) }
        setTextViewText(R.id.world_title, headline(event))
        color(this, R.id.world_title, "setTextColor") { it.ink }
        setTextViewText(R.id.world_when, since(event).removePrefix("Since ").replace("For a week or longer", "A week or more"))
        color(this, R.id.world_when, "setTextColor") { it.quiet }
        setOnClickPendingIntent(R.id.world_page, open(event))
    }

    /** Two colours, and the launcher takes the one for light or dark. */
    private fun color(views: RemoteViews, id: Int, method: String, of: (WorldLook) -> Int) {
        if (both && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            views.setColorInt(id, method, of(looks.first), of(looks.second))
        } else {
            views.setInt(id, method, of(look))
        }
    }

    private fun open(event: WorldEvent?): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).setAction(WorldWatch.EVENT)
        if (event != null) {
            // Android tells intents apart by their address, not by the extras.
            intent.setData(Uri.fromParts("holdfast-world", event.id, null))
                .putExtra("id", event.id).putExtra("kind", event.kind)
        }
        return PendingIntent.getActivity(
            context, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    private fun icon(kind: String): Bitmap? =
        iconOf(kind).takeIf { it != 0 }?.let { BitmapFactory.decodeResource(context.resources, it) }

    private fun iconOf(kind: String) = when (kind) {
        "quake" -> R.drawable.world_quake
        "eruption" -> R.drawable.world_eruption
        "tsunami" -> R.drawable.world_tsunami
        "storm" -> R.drawable.world_storm
        "flood" -> R.drawable.world_flood
        "fire" -> R.drawable.world_fire
        "drought" -> R.drawable.world_drought
        "outage" -> R.drawable.world_outage
        "weather" -> R.drawable.world_weather
        "solar" -> R.drawable.world_solar
        else -> 0
    }

    /** The app's title. Beside a list of volcanoes a name is enough; here it may be all there is. */
    fun headline(event: WorldEvent) =
        if (event.kind == "eruption" && event.name.isNotEmpty()) "${event.name} erupting" else event.title

    /**
     * Since when, by the clock: "3 hours ago" would go on saying so for as
     * long as the widget isn't drawn again.
     */
    fun since(event: WorldEvent): String = when (event.kind) {
        "quake" -> clock(event.from)
        "tsunami", "outage" -> "Since ${clock(event.from)}"
        "eruption" -> if (Duration.between(event.from, now).toDays() >= 6) "For a week or longer" else "Since ${dayAndMonth(event.from)}"
        else -> "Since ${dayAndMonth(event.from)}"
    }

    /** How fresh it all is. [short] is for the smallest size, where the time must not be what gets cut off. */
    fun checked(short: Boolean = false): String {
        val at = picture?.now ?: return if (store.online) "Not checked yet" else "Offline mode"
        val old = Duration.between(at, now) > Duration.ofHours(2)
        val how = when {
            !store.online -> if (short) "Offline, as of" else "Offline mode. Last checked"
            old -> "Last checked"
            else -> "Checked"
        }
        return "$how ${clock(at)}"
    }

    /** "14:05", with the day when it wasn't today, by the phone's clock. */
    private fun clock(at: Instant): String {
        val there = at.atZone(zone)
        val time = DateTimeFormatter.ofPattern(if (DateFormat.is24HourFormat(context)) "HH:mm" else "h:mm a", Locale.ENGLISH)
            .format(there)
        val days = now.atZone(zone).toLocalDate().toEpochDay() - there.toLocalDate().toEpochDay()
        return when {
            days == 0L -> time
            days in 1..6 -> "${DateTimeFormatter.ofPattern("EEE", Locale.ENGLISH).format(there)} $time"
            else -> "${there.dayOfMonth} ${DateTimeFormatter.ofPattern("MMM", Locale.ENGLISH).format(there)}"
        }
    }

    companion object {
        const val PAGES = 5

        fun of(context: Context): WorldFace {
            val store = WorldStore(context)
            // The phone's own switch for "remove animations" counts as well.
            val still = Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
            return WorldFace(context, store, Instant.now(), ZoneId.systemDefault(), still = store.calm || still)
        }
    }
}
