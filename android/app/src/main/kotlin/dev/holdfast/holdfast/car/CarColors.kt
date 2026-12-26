package dev.holdfast.holdfast.car

/**
 * The colours of everything in the car: the map Holdfast draws, the card the
 * car draws for it, and the pictures on the lists.
 */
data class CarColors(
    val land: Int,
    val water: Int,
    val street: Int,
    val road: Int,
    val highway: Int,
    val text: Int,
    val halo: Int,
    /** Your road, and its edge. */
    val route: Int,
    val routeCasing: Int,
    /** Your road after the next stop. */
    val later: Int,
    /** The one button that matters most, and what is written on it. */
    val button: Int,
    val onButton: Int,
    /** The card while nothing threatens you. The car writes on it in white. */
    val card: Int,
    /** On the map: where a hazard will be, and where it is. */
    val warning: Int,
    val danger: Int,
    /** The card when something is coming, and when it is here. The same in every theme. */
    val soonCard: Int = 0xFF7A4300.toInt(),
    val nowCard: Int = 0xFFB3261E.toInt(),
    /** Your road where the traffic is slow and where it stands, each with the cars drawn on it. */
    val slow: Int = warning,
    val slowCars: Int = 0xFF1D2226.toInt(),
    val standing: Int = danger,
    val standingCars: Int = 0xFFFFFFFF.toInt(),
    /** Over the road ahead; and what it turns into as the light goes, where it does. */
    val sky: Sky = Sky.DAY,
    val night: Sky? = null,
) {
    fun card(state: CarNow.State) = when (state) {
        CarNow.State.CLEAR -> card
        CarNow.State.SOON -> soonCard
        CarNow.State.NOW -> nowCard
    }
}

/**
 * The themes to choose from in Settings (lib/car/car_theme.dart has the same
 * names). Each has one bright colour, and that is always your road.
 *
 * Words are dark on light or light on dark, never black on green: CarColorsTest
 * holds every pair to the contrast that road signs are read at.
 */
enum class CarTheme(val day: CarColors, val dusk: CarColors) {
    /** Neutral, with your road in ink by day and ice after dark. */
    GRAPHITE(
        day = CarColors(
            land = 0xFFF1F2F3.toInt(),
            water = 0xFF9CC6DE.toInt(),
            street = 0xFFD6D9DC.toInt(),
            road = 0xFFBCC2C7.toInt(),
            highway = 0xFF8A939B.toInt(),
            text = 0xFF1D252B.toInt(),
            halo = 0xFFFFFFFF.toInt(),
            route = 0xFF13202A.toInt(),
            routeCasing = 0xFFFFFFFF.toInt(),
            later = 0xFF8B979F.toInt(),
            button = 0xFF13202A.toInt(),
            onButton = 0xFFFFFFFF.toInt(),
            card = 0xFF1E272E.toInt(),
            warning = 0xFFE08A00.toInt(),
            danger = 0xFFC4201A.toInt(),
        ),
        dusk = CarColors(
            land = 0xFF20272D.toInt(),
            water = 0xFF3D6076.toInt(),
            street = 0xFF363F46.toInt(),
            road = 0xFF525D66.toInt(),
            highway = 0xFF87929B.toInt(),
            text = 0xFFF3F1EC.toInt(),
            halo = 0xFF141A1E.toInt(),
            route = 0xFFF2FBFF.toInt(),
            routeCasing = 0xFF2B6F8D.toInt(),
            later = 0xFF7F9AA7.toInt(),
            button = 0xFFF2FBFF.toInt(),
            onButton = 0xFF13202A.toInt(),
            card = 0xFF2D373F.toInt(),
            warning = 0xFFFFB627.toInt(),
            danger = 0xFFFF4B3A.toInt(),
            sky = Sky.DUSK,
            night = Sky.NIGHT,
        ),
    ),

    /** Green, with white on it wherever there are words. */
    FOREST(
        day = CarColors(
            land = 0xFFF0F3EE.toInt(),
            water = 0xFF9CC6DE.toInt(),
            street = 0xFFD3DAD4.toInt(),
            road = 0xFFB6C2B9.toInt(),
            highway = 0xFF849489.toInt(),
            text = 0xFF16281F.toInt(),
            halo = 0xFFFFFFFF.toInt(),
            route = 0xFF12754A.toInt(),
            routeCasing = 0xFFFFFFFF.toInt(),
            later = 0xFF8DBDA5.toInt(),
            button = 0xFF12754A.toInt(),
            onButton = 0xFFFFFFFF.toInt(),
            card = 0xFF125C3C.toInt(),
            warning = 0xFFE08A00.toInt(),
            danger = 0xFFC4201A.toInt(),
        ),
        dusk = CarColors(
            land = 0xFF182520.toInt(),
            water = 0xFF3A6470.toInt(),
            street = 0xFF2C3D35.toInt(),
            road = 0xFF475C51.toInt(),
            highway = 0xFF80948A.toInt(),
            text = 0xFFF3F1EC.toInt(),
            halo = 0xFF141A1E.toInt(),
            route = 0xFF188050.toInt(),
            routeCasing = 0xFFF4FFF9.toInt(),
            later = 0xFF2F6B4D.toInt(),
            button = 0xFF177A4A.toInt(),
            onButton = 0xFFFFFFFF.toInt(),
            card = 0xFF145A3B.toInt(),
            warning = 0xFFFFB627.toInt(),
            danger = 0xFFFF4B3A.toInt(),
            sky = Sky.DUSK,
            night = Sky.NIGHT,
        ),
    ),

    /** Pink and violet. */
    SUNSET(
        day = CarColors(
            land = 0xFFF2F2F6.toInt(),
            water = 0xFF9CC6DE.toInt(),
            street = 0xFFD2D5E0.toInt(),
            road = 0xFFB3B8CA.toInt(),
            highway = 0xFF7A829F.toInt(),
            text = 0xFF20243C.toInt(),
            halo = 0xFFFFFFFF.toInt(),
            route = 0xFFC8006F.toInt(),
            routeCasing = 0xFFFFFFFF.toInt(),
            later = 0xFFD98AB4.toInt(),
            button = 0xFFC8006F.toInt(),
            onButton = 0xFFFFFFFF.toInt(),
            card = 0xFF23265C.toInt(),
            warning = 0xFFE08A00.toInt(),
            danger = 0xFFC4201A.toInt(),
        ),
        dusk = CarColors(
            land = 0xFF262644.toInt(),
            water = 0xFF4A5F9C.toInt(),
            street = 0xFF3B3C60.toInt(),
            road = 0xFF5A5B85.toInt(),
            highway = 0xFF9C97BD.toInt(),
            text = 0xFFF3F1EC.toInt(),
            halo = 0xFF1A1A34.toInt(),
            route = 0xFFFF5FAE.toInt(),
            routeCasing = 0xFF33112C.toInt(),
            later = 0xFF93487A.toInt(),
            button = 0xFFC8006F.toInt(),
            onButton = 0xFFFFFFFF.toInt(),
            card = 0xFF2B2D63.toInt(),
            warning = 0xFFFFB627.toInt(),
            danger = 0xFFFF4B3A.toInt(),
            sky = Sky.VIOLET_DUSK,
            night = Sky.VIOLET_NIGHT,
        ),
    ),

    /** Your road in warm copper. */
    COPPER(
        day = CarColors(
            land = 0xFFF1F2F3.toInt(),
            water = 0xFF9CC6DE.toInt(),
            street = 0xFFD6D9DC.toInt(),
            road = 0xFFBCC2C7.toInt(),
            highway = 0xFF8A939B.toInt(),
            text = 0xFF1D252B.toInt(),
            halo = 0xFFFFFFFF.toInt(),
            route = 0xFFB8480A.toInt(),
            routeCasing = 0xFFFFFFFF.toInt(),
            later = 0xFFD9A585.toInt(),
            button = 0xFFB8480A.toInt(),
            onButton = 0xFFFFFFFF.toInt(),
            card = 0xFF1E272E.toInt(),
            warning = 0xFFE08A00.toInt(),
            danger = 0xFFC4201A.toInt(),
        ),
        dusk = CarColors(
            land = 0xFF20272D.toInt(),
            water = 0xFF3D6076.toInt(),
            street = 0xFF363F46.toInt(),
            road = 0xFF525D66.toInt(),
            highway = 0xFF87929B.toInt(),
            text = 0xFFF3F1EC.toInt(),
            halo = 0xFF141A1E.toInt(),
            route = 0xFFFF8A3C.toInt(),
            routeCasing = 0xFF3A1A06.toInt(),
            later = 0xFF97582F.toInt(),
            button = 0xFFFF8A3C.toInt(),
            onButton = 0xFF2A1204.toInt(),
            card = 0xFF2D373F.toInt(),
            warning = 0xFFFFB627.toInt(),
            danger = 0xFFFF4B3A.toInt(),
            sky = Sky.DUSK,
            night = Sky.NIGHT,
        ),
    ),

    /** The yellow and black of road signs. */
    ROAD(
        day = CarColors(
            land = 0xFFF1F2F3.toInt(),
            water = 0xFF9CC6DE.toInt(),
            street = 0xFFD6D9DC.toInt(),
            road = 0xFFBCC2C7.toInt(),
            highway = 0xFF8A939B.toInt(),
            text = 0xFF1D252B.toInt(),
            halo = 0xFFFFFFFF.toInt(),
            route = 0xFFFFC800.toInt(),
            routeCasing = 0xFF1D2226.toInt(),
            later = 0xFFB99A34.toInt(),
            button = 0xFFFFC800.toInt(),
            onButton = 0xFF1D2226.toInt(),
            card = 0xFF1E272E.toInt(),
            warning = 0xFFE08A00.toInt(),
            danger = 0xFFC4201A.toInt(),
        ),
        dusk = CarColors(
            land = 0xFF20272D.toInt(),
            water = 0xFF3D6076.toInt(),
            street = 0xFF363F46.toInt(),
            road = 0xFF525D66.toInt(),
            highway = 0xFF87929B.toInt(),
            text = 0xFFF3F1EC.toInt(),
            halo = 0xFF141A1E.toInt(),
            route = 0xFFFFD60A.toInt(),
            routeCasing = 0xFF1B1700.toInt(),
            later = 0xFF94800F.toInt(),
            button = 0xFFFFD60A.toInt(),
            onButton = 0xFF1D1A00.toInt(),
            card = 0xFF2D373F.toInt(),
            warning = 0xFFFFB627.toInt(),
            danger = 0xFFFF4B3A.toInt(),
            sky = Sky.DUSK,
            night = Sky.NIGHT,
        ),
    );

    companion object {
        /** Night vision, chosen on the phone. Reds only, whatever the theme. */
        val nightVision = CarColors(
            land = 0xFF000000.toInt(),
            water = 0xFF170200.toInt(),
            street = 0xFF420A00.toInt(),
            road = 0xFF5E0E00.toInt(),
            highway = 0xFF8A1500.toInt(),
            text = 0xFFC41C00.toInt(),
            halo = 0xFF000000.toInt(),
            route = 0xFFFF2200.toInt(),
            routeCasing = 0xFF000000.toInt(),
            later = 0xFF7A1200.toInt(),
            button = 0xFF1C0400.toInt(),
            onButton = 0xFFFF2200.toInt(),
            card = 0xFF000000.toInt(),
            warning = 0xFFFF2200.toInt(),
            danger = 0xFFFF2200.toInt(),
            soonCard = 0xFF1C0400.toInt(),
            nowCard = 0xFF3D0900.toInt(),
            slow = 0xFF6B1000.toInt(),
            slowCars = 0xFFFF2200.toInt(),
            standing = 0xFF3D0900.toInt(),
            standingCars = 0xFFFF2200.toInt(),
            sky = Sky.RED,
        )

        /** What the phone has chosen, as it looks by day or after dark. */
        fun now(dark: Boolean): CarColors {
            val now = CarLink.now
            if (now?.nightVision == true) return nightVision
            return of(now?.theme).let { if (dark) it.dusk else it.day }
        }

        /** The theme the phone names; a name from a newer phone app is the first. */
        fun of(name: String?) = entries.firstOrNull { it.name.equals(name, ignoreCase = true) } ?: GRAPHITE
    }
}
