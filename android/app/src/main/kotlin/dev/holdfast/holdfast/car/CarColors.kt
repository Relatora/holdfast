package dev.holdfast.holdfast.car

/**
 * The app's looks, for the car: the same colours as
 * lib/map/map_palette.dart and lib/theme/holdfast_colors.dart.
 */
class CarColors(
    val land: Int,
    val water: Int,
    val street: Int,
    val road: Int,
    val highway: Int,
    val text: Int,
    val halo: Int,
    val ink: Int,
    val route: Int,
    val routeCasing: Int,
    val clear: Int,
    val soon: Int,
    val now: Int,
    val onField: Int,
) {
    fun field(state: CarNow.State) = when (state) {
        CarNow.State.CLEAR -> clear
        CarNow.State.SOON -> soon
        CarNow.State.NOW -> now
    }

    companion object {
        /** After dark, when the car says it is. */
        val dusk = CarColors(
            land = 0xFF16302F.toInt(),
            water = 0xFF0A1C27.toInt(),
            street = 0xFF3A5759.toInt(),
            road = 0xFF54716F.toInt(),
            highway = 0xFF7D968F.toInt(),
            text = 0xFFCFDCD2.toInt(),
            halo = 0xFF12292B.toInt(),
            ink = 0xFFEAF1EA.toInt(),
            route = 0xFFFFF3C4.toInt(),
            routeCasing = 0xFF0A1A1E.toInt(),
            clear = 0xFFA6DCC2.toInt(),
            soon = 0xFFFFB627.toInt(),
            now = 0xFFFF6F52.toInt(),
            onField = 0xFF0D2024.toInt(),
        )

        val day = CarColors(
            land = 0xFFDBE4D6.toInt(),
            water = 0xFF8FBCCB.toInt(),
            street = 0xFFFFFFFF.toInt(),
            road = 0xFFFFFFFF.toInt(),
            highway = 0xFFF7D98A.toInt(),
            text = 0xFF294349.toInt(),
            halo = 0xFFE6EDE1.toInt(),
            ink = 0xFF10262B.toInt(),
            route = 0xFF17434F.toInt(),
            routeCasing = 0xFFFFFFFF.toInt(),
            clear = 0xFF7CCFA8.toInt(),
            soon = 0xFFFFB627.toInt(),
            now = 0xFFFF6A4A.toInt(),
            onField = 0xFF0D2024.toInt(),
        )

        /** Night vision, chosen on the phone. Reds only. */
        val night = CarColors(
            land = 0xFF000000.toInt(),
            water = 0xFF170200.toInt(),
            street = 0xFF420A00.toInt(),
            road = 0xFF5E0E00.toInt(),
            highway = 0xFF8A1500.toInt(),
            text = 0xFFC41C00.toInt(),
            halo = 0xFF000000.toInt(),
            ink = 0xFFFF2200.toInt(),
            route = 0xFFFF2200.toInt(),
            routeCasing = 0xFF000000.toInt(),
            clear = 0xFF000000.toInt(),
            soon = 0xFF1C0400.toInt(),
            now = 0xFF3D0900.toInt(),
            onField = 0xFFFF2200.toInt(),
        )
    }
}
