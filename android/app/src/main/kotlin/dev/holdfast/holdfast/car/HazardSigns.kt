package dev.holdfast.holdfast.car

import android.graphics.Color
import androidx.core.graphics.ColorUtils

/**
 * The colour each kind of hazard has on the map, by its name in
 * lib/hazards/hazard.dart. They are the phone's, from HazardTypeStyle in
 * lib/map/hazard_marker.dart; test/car/hazard_signs_test.dart holds the two
 * together. The pictures are in [CarIcons].
 */
object HazardSigns {
    private val kinds = mapOf(
        "fire" to 0xFFFF5A1F.toInt(),
        "flood" to 0xFF2F80ED.toInt(),
        "roadBlocked" to 0xFFF2A007.toInt(),
        "powerLines" to 0xFFF5C400.toInt(),
        "gasLeak" to 0xFF9B51E0.toInt(),
        "chemicalSpill" to 0xFF27AE60.toInt(),
        "structuralCollapse" to 0xFF8D6E63.toInt(),
        "contaminatedWater" to 0xFF00A3A3.toInt(),
        "police" to 0xFF3D5AFE.toInt(),
        "peopleHurt" to 0xFFE53970.toInt(),
        "volcanicAsh" to 0xFF78909C.toInt(),
        "volcanicEruption" to 0xFF8E2A12.toInt(),
        "earthquake" to 0xFFA1590C.toInt(),
        "lava" to 0xFFD84315.toInt(),
        "tsunami" to 0xFF0277BD.toInt(),
        "nuclearDetonation" to 0xFFB71C1C.toInt(),
        "radiation" to 0xFFC6A700.toInt(),
        "leadDust" to 0xFF546E8A.toInt(),
        "emp" to 0xFFC2299A.toInt(),
        "noInternet" to 0xFF5B5FC7.toInt(),
        "trafficJam" to 0xFFD9480F.toInt(),
        "crash" to 0xFFD7263D.toInt(),
        "stoppedVehicle" to 0xFF7A5AC8.toInt(),
        "roadObject" to 0xFFA9713A.toInt(),
        "roadworks" to 0xFFF07F00.toInt(),
        "roadWeather" to 0xFF3F9CC4.toInt(),
        "other" to 0xFF757575.toInt(),
        "unrest" to 0xFFFF6F52.toInt(),
    )

    /** At night only the theme's red is safe for the eyes. */
    fun color(kind: String, on: CarColors): Int =
        if (on === CarTheme.nightVision) on.danger else kinds[kind] ?: kinds.getValue("other")

    /** What is drawn on [ground]: white wherever that can be seen. */
    fun ink(ground: Int, on: CarColors): Int = when {
        on === CarTheme.nightVision -> on.halo
        ColorUtils.calculateContrast(Color.WHITE, ground) >= 2.4 -> Color.WHITE
        else -> 0xFF15191C.toInt()
    }

    /** The edge that lifts a sign off the map. */
    fun rim(on: CarColors): Int = if (on === CarTheme.nightVision) on.halo else Color.WHITE

    /** [color], lighter or darker until it can be read on [ground]. */
    fun readable(color: Int, ground: Int): Int {
        val to = if (ColorUtils.calculateLuminance(ground) < 0.2) Color.WHITE else Color.BLACK
        return (0..19).map { ColorUtils.blendARGB(color, to, it / 20f) }
            .firstOrNull { ColorUtils.calculateContrast(it, ground) >= 4.5 } ?: to
    }
}
