package dev.holdfast.holdfast.car

import android.graphics.Color
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin

/** The sky over the road ahead: overhead, at the horizon, and the haze under it. */
data class Sky(val top: Int, val bottom: Int, val haze: Int) {
    /** This sky on its way to [other]: 0 is all this one, 1 all the other. */
    fun towards(other: Sky, t: Float) = Sky(mix(top, other.top, t), mix(bottom, other.bottom, t), mix(haze, other.haze, t))

    companion object {
        val DAY = Sky(0xFF4F9BD0.toInt(), 0xFFD3E6F0.toInt(), 0xFFE2EBF0.toInt())
        val DUSK = Sky(0xFF14232F.toInt(), 0xFFF0A462.toInt(), 0xFFA87750.toInt())
        val NIGHT = Sky(0xFF020406.toInt(), 0xFF16222C.toInt(), 0xFF1D262D.toInt())
        val VIOLET_DUSK = Sky(0xFF1B1F4B.toInt(), 0xFFF3915F.toInt(), 0xFFC56F63.toInt())
        val VIOLET_NIGHT = Sky(0xFF03040C.toInt(), 0xFF1C2547.toInt(), 0xFF23284A.toInt())
        val RED = Sky(0xFF000000.toInt(), 0xFF190000.toInt(), 0xFF160000.toInt())

        private fun mix(a: Int, b: Int, t: Float): Int {
            fun part(of: (Int) -> Int) = (of(a) + (of(b) - of(a)) * t).toInt()
            return Color.rgb(part(Color::red), part(Color::green), part(Color::blue))
        }

        /**
         * How dark it is at a place, from 0 at sunset to 1 once the last light
         * has gone, 12 degrees under the horizon.
         */
        fun darkness(lat: Double, lon: Double, millis: Long) = (-sunHeight(lat, lon, millis) / 12).coerceIn(0.0, 1.0).toFloat()

        /**
         * The sun's height over the horizon in degrees, to within a degree: the
         * Astronomical Almanac's short formula.
         */
        internal fun sunHeight(lat: Double, lon: Double, millis: Long): Double {
            val days = (millis - NOON_2000) / 86_400_000.0
            val anomaly = Math.toRadians(357.529 + 0.98560028 * days)
            val longitude = Math.toRadians(280.459 + 0.98564736 * days + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly))
            val tilt = Math.toRadians(23.439)
            val ascension = atan2(cos(tilt) * sin(longitude), cos(longitude))
            val declination = asin(sin(tilt) * sin(longitude))
            val turned = Math.toRadians((18.697374558 + 24.06570982441908 * days) * 15 + lon) - ascension
            val here = Math.toRadians(lat)
            return Math.toDegrees(asin(sin(here) * sin(declination) + cos(here) * cos(declination) * cos(turned)))
        }

        /** 1 January 2000, 12:00 UTC. */
        private const val NOON_2000 = 946_728_000_000
    }
}
