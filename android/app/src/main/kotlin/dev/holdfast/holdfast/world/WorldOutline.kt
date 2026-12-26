package dev.holdfast.holdfast.world

import android.content.Context
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

/** One line of places: a coast, all the way round, or a border. */
class OutlineLine(degrees: DoubleArray) {
    /** In degrees. */
    val lon: DoubleArray
    val lat: DoubleArray

    /** The same places as points on a ball of radius one. */
    val x: DoubleArray
    val y: DoubleArray
    val z: DoubleArray

    init {
        // Long straight stretches get points in between, or they would cut
        // corners across a globe.
        val lons = ArrayList<Double>(degrees.size / 2)
        val lats = ArrayList<Double>(degrees.size / 2)
        for (i in degrees.indices step 2) {
            if (i > 0) {
                val east = degrees[i] - degrees[i - 2]
                val north = degrees[i + 1] - degrees[i - 1]
                val steps = ceil(max(abs(east), abs(north)) / 2).toInt()
                for (s in 1 until steps) {
                    lons += degrees[i - 2] + east * s / steps
                    lats += degrees[i - 1] + north * s / steps
                }
            }
            lons += degrees[i]
            lats += degrees[i + 1]
        }
        lon = lons.toDoubleArray()
        lat = lats.toDoubleArray()
        x = DoubleArray(size) { cos(lat[it] * RAD) * cos(lon[it] * RAD) }
        y = DoubleArray(size) { cos(lat[it] * RAD) * sin(lon[it] * RAD) }
        z = DoubleArray(size) { sin(lat[it] * RAD) }
    }

    val size get() = lon.size

    private val west = lon.min()
    private val east = lon.max()
    private val south = lat.min()
    private val north = lat.max()

    /** The world was cut open at 180 degrees and along the bottom: no coast. */
    fun isCut(i: Int): Boolean {
        val j = (i + 1) % size
        return abs(lon[i]) > 179.9 && abs(lon[j]) > 179.9 || lat[i] < -89 && lat[j] < -89
    }

    /** Whether the place is inside, for a line that goes all the way round. */
    fun contains(atLon: Double, atLat: Double): Boolean {
        if (atLon < west || atLon > east || atLat < south || atLat > north) return false
        var inside = false
        var j = size - 1
        for (i in 0 until size) {
            if ((lat[i] > atLat) != (lat[j] > atLat) &&
                atLon < (lon[j] - lon[i]) * (atLat - lat[i]) / (lat[j] - lat[i]) + lon[i]
            ) {
                inside = !inside
            }
            j = i
        }
        return inside
    }

    /** How far the place is from the line, in degrees on the flat map. */
    fun distanceTo(atLon: Double, atLat: Double): Double {
        var least = Double.MAX_VALUE
        var j = size - 1
        for (i in 0 until size) {
            val dx = lon[i] - lon[j]
            val dy = lat[i] - lat[j]
            val length = dx * dx + dy * dy
            val t = if (length == 0.0) 0.0 else (((atLon - lon[j]) * dx + (atLat - lat[j]) * dy) / length).coerceIn(0.0, 1.0)
            val ox = atLon - lon[j] - t * dx
            val oy = atLat - lat[j] - t * dy
            least = minOf(least, ox * ox + oy * oy)
            j = i
        }
        return sqrt(least)
    }
}

/**
 * Land, lakes and borders: the file the app's own globe is drawn from
 * (tool/world_outline.py makes it, lib/centre/globe/world_outline.dart reads
 * it there).
 */
class WorldOutline(land: List<OutlineLine>, lakes: List<OutlineLine>, val borders: List<OutlineLine>) {
    val shores = land + lakes

    companion object {
        fun read(context: Context) = context.assets.open("flutter_assets/assets/world/outline.bin").use(::read)

        fun read(file: InputStream): WorldOutline {
            val data = ByteBuffer.wrap(file.readBytes())
            require(data.int == 0x48465731) { "Not a world outline" }
            data.order(ByteOrder.LITTLE_ENDIAN)
            fun next() = data.short.toInt() and 0xFFFF
            fun group(): List<OutlineLine> {
                val sizes = List(next()) { next() }
                return sizes.map { size -> OutlineLine(DoubleArray(size * 2) { data.short / 100.0 }) }
            }
            return WorldOutline(group(), group(), group())
        }
    }
}

internal const val RAD = PI / 180
