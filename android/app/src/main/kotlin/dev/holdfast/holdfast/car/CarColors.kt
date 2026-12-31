package dev.holdfast.holdfast.car

/**
 * The colours of everything in the car: the map Holdfast draws, the card the
 * car draws for it, and the pictures on the lists.
 */
data class CarColors(
    val land: Int,
    /** Parks and woods. */
    val green: Int,
    val water: Int,
    val street: Int,
    val road: Int,
    /** The edge of both, and the motorways with theirs. */
    val streetEdge: Int,
    val highway: Int,
    val highwayEdge: Int,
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
    /** What your road turns into on its way to the horizon. */
    val routeFar: Int = route,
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
    /** Everything in colour, with your road from teal beside you to deep sea far away. */
    SUNNY(
        day = CarColors(
            land = 0xFFF2F0EA.toInt(),
            green = 0xFFC3E2B0.toInt(),
            water = 0xFF79C3EA.toInt(),
            street = 0xFFFFFFFF.toInt(),
            road = 0xFFFFF3B8.toInt(),
            streetEdge = 0xFFC2BA9C.toInt(),
            highway = 0xFFFFB648.toInt(),
            highwayEdge = 0xFFB56A0A.toInt(),
            text = 0xFF17242E.toInt(),
            halo = 0xFFFFFFFF.toInt(),
            route = 0xFF00796D.toInt(),
            routeCasing = 0xFFFFFFFF.toInt(),
            later = 0xFF7FA9C9.toInt(),
            button = 0xFF0B6E78.toInt(),
            onButton = 0xFFFFFFFF.toInt(),
            card = 0xFF0F4A5A.toInt(),
            warning = 0xFFE08A00.toInt(),
            danger = 0xFFC4201A.toInt(),
            routeFar = 0xFF0B5C7A.toInt(),
        ),
        dusk = CarColors(
            land = 0xFF1B2631.toInt(),
            green = 0xFF1F3D35.toInt(),
            water = 0xFF1F5377.toInt(),
            street = 0xFF3E4E60.toInt(),
            road = 0xFF605F4C.toInt(),
            streetEdge = 0xFF101820.toInt(),
            highway = 0xFF96602B.toInt(),
            highwayEdge = 0xFF241404.toInt(),
            text = 0xFFF3F1EC.toInt(),
            halo = 0xFF0E161D.toInt(),
            route = 0xFF2FE3C6.toInt(),
            routeCasing = 0xFF07222E.toInt(),
            later = 0xFF4F7F9B.toInt(),
            button = 0xFF0F7680.toInt(),
            onButton = 0xFFFFFFFF.toInt(),
            card = 0xFF0F4A5A.toInt(),
            warning = 0xFFFFB627.toInt(),
            danger = 0xFFFF4B3A.toInt(),
            sky = Sky.DUSK,
            night = Sky.NIGHT,
            routeFar = 0xFF5CC4F0.toInt(),
        ),
    ),

    /** Sunny with its main roads and motorways in gold. */
    GOLD(
        day = SUNNY.day.copy(
            road = 0xFFFFE7A0.toInt(),
            streetEdge = 0xFFC2B98E.toInt(),
            highway = 0xFFFFCB4D.toInt(),
            highwayEdge = 0xFFA87A0C.toInt(),
        ),
        dusk = SUNNY.dusk.copy(
            road = 0xFF6B6038.toInt(),
            streetEdge = 0xFF101820.toInt(),
            highway = 0xFF86681F.toInt(),
            highwayEdge = 0xFF1E1604.toInt(),
        ),
    ),

    /** Sunny with white roads, and motorways in blue-grey. */
    SLATE(
        day = SUNNY.day.copy(
            road = 0xFFFFFFFF.toInt(),
            streetEdge = 0xFFB7BDC4.toInt(),
            highway = 0xFFBCCBDB.toInt(),
            highwayEdge = 0xFF6F869D.toInt(),
        ),
        dusk = SUNNY.dusk.copy(
            road = 0xFF4B5D71.toInt(),
            streetEdge = 0xFF101820.toInt(),
            highway = 0xFF5C7590.toInt(),
            highwayEdge = 0xFF0E1822.toInt(),
        ),
    ),

    /** Sunny with white roads, and motorways in sand. */
    SAND(
        day = SUNNY.day.copy(
            road = 0xFFFFFFFF.toInt(),
            streetEdge = 0xFFBFB9AB.toInt(),
            highway = 0xFFD3CBB8.toInt(),
            highwayEdge = 0xFF8E8369.toInt(),
        ),
        dusk = SUNNY.dusk.copy(
            road = 0xFF55585B.toInt(),
            streetEdge = 0xFF101820.toInt(),
            highway = 0xFF716A5B.toInt(),
            highwayEdge = 0xFF17140E.toInt(),
        ),
    ),

    /** Neutral, with your road in ink by day and ice after dark. */
    GRAPHITE(
        day = CarColors(
            land = 0xFFECEEEF.toInt(),
            green = 0xFFCFE0C8.toInt(),
            water = 0xFF93C6E2.toInt(),
            street = 0xFFFFFFFF.toInt(),
            road = 0xFFFFFFFF.toInt(),
            streetEdge = 0xFFB9C0C5.toInt(),
            highway = 0xFFD3DAE0.toInt(),
            highwayEdge = 0xFF87929B.toInt(),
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
            green = 0xFF26382F.toInt(),
            water = 0xFF2D5A74.toInt(),
            street = 0xFF434E57.toInt(),
            road = 0xFF606C76.toInt(),
            streetEdge = 0xFF12171B.toInt(),
            highway = 0xFF75808A.toInt(),
            highwayEdge = 0xFF1A2025.toInt(),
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
            land = 0xFFEEF3E8.toInt(),
            green = 0xFFBBDDAA.toInt(),
            water = 0xFF7CC4E3.toInt(),
            street = 0xFFFFFFFF.toInt(),
            road = 0xFFF6F1CF.toInt(),
            streetEdge = 0xFFB9C4B4.toInt(),
            highway = 0xFFF2C66E.toInt(),
            highwayEdge = 0xFFB98A2C.toInt(),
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
            land = 0xFF16241E.toInt(),
            green = 0xFF1F4431.toInt(),
            water = 0xFF1F5668.toInt(),
            street = 0xFF37504A.toInt(),
            road = 0xFF56756A.toInt(),
            streetEdge = 0xFF0C1511.toInt(),
            highway = 0xFFAD8A48.toInt(),
            highwayEdge = 0xFF241B0A.toInt(),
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
            land = 0xFFF3EFF4.toInt(),
            green = 0xFFCBE2BE.toInt(),
            water = 0xFF8DBDEB.toInt(),
            street = 0xFFFFFFFF.toInt(),
            road = 0xFFFFEBDD.toInt(),
            streetEdge = 0xFFC6BECB.toInt(),
            highway = 0xFFFFBE8A.toInt(),
            highwayEdge = 0xFFCF7E48.toInt(),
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
            land = 0xFF24243F.toInt(),
            green = 0xFF28433F.toInt(),
            water = 0xFF36529B.toInt(),
            street = 0xFF45466C.toInt(),
            road = 0xFF676892.toInt(),
            streetEdge = 0xFF14142A.toInt(),
            highway = 0xFFC08A6A.toInt(),
            highwayEdge = 0xFF2E1A1A.toInt(),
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
            land = 0xFFF1EFEA.toInt(),
            green = 0xFFC3E2B0.toInt(),
            water = 0xFF79C3EA.toInt(),
            street = 0xFFFFFFFF.toInt(),
            road = 0xFFFFFFFF.toInt(),
            streetEdge = 0xFFC4BFB2.toInt(),
            highway = 0xFFD9DDE0.toInt(),
            highwayEdge = 0xFF8A9299.toInt(),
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
            land = 0xFF1B2631.toInt(),
            green = 0xFF1F3D35.toInt(),
            water = 0xFF1F5377.toInt(),
            street = 0xFF3E4E60.toInt(),
            road = 0xFF5C7086.toInt(),
            streetEdge = 0xFF101820.toInt(),
            highway = 0xFF6F7A84.toInt(),
            highwayEdge = 0xFF14191D.toInt(),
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
            land = 0xFFECEEEF.toInt(),
            green = 0xFFCFE0C8.toInt(),
            water = 0xFF93C6E2.toInt(),
            street = 0xFFFFFFFF.toInt(),
            road = 0xFFFFFFFF.toInt(),
            streetEdge = 0xFFB9C0C5.toInt(),
            highway = 0xFFD3DAE0.toInt(),
            highwayEdge = 0xFF87929B.toInt(),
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
            green = 0xFF26382F.toInt(),
            water = 0xFF2D5A74.toInt(),
            street = 0xFF434E57.toInt(),
            road = 0xFF606C76.toInt(),
            streetEdge = 0xFF12171B.toInt(),
            highway = 0xFF8E99A2.toInt(),
            highwayEdge = 0xFF1A2025.toInt(),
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

    /** As the phone calls it. */
    val title = name.lowercase().replaceFirstChar(Char::uppercase)

    private fun at(dark: Boolean) = if (dark) dusk else day

    companion object {
        /** Night vision, chosen on the phone. Reds only, whatever the theme. */
        val nightVision = CarColors(
            land = 0xFF000000.toInt(),
            green = 0xFF0C0100.toInt(),
            water = 0xFF1F0300.toInt(),
            street = 0xFF420A00.toInt(),
            road = 0xFF5E0E00.toInt(),
            streetEdge = 0xFF000000.toInt(),
            highway = 0xFF8A1500.toInt(),
            highwayEdge = 0xFF000000.toInt(),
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
        fun now(dark: Boolean): CarColors = if (CarLink.now?.nightVision == true) nightVision else look(of(CarLink.now?.theme), dark)

        /**
         * [theme] as the map would show it in a car that is [dark] or not: the
         * phone may have said to keep it light or dark.
         */
        fun look(theme: CarTheme, dark: Boolean): CarColors = theme.at(CarLight.of(CarLink.now?.light).dark ?: dark)

        /**
         * For the buttons that the car draws. They stand among its own, which
         * stay light or dark with the car whatever was picked for the map.
         */
        fun withCar(dark: Boolean): CarColors = if (CarLink.now?.nightVision == true) nightVision else of(CarLink.now?.theme).at(dark)

        /** The theme the phone names; one this car app doesn't know is the first. */
        fun of(name: String?) = entries.firstOrNull { it.name.equals(name, ignoreCase = true) } ?: SUNNY
    }
}

/** Which of a theme's two looks the map has: [dark] or not, or null for what the car says. */
enum class CarLight(val title: String, val icon: String, val dark: Boolean?) {
    CAR("With the car", "car", null),
    LIGHT("Light", "sun", false),
    DARK("Dark", "moon", true);

    companion object {
        fun of(name: String?) = entries.firstOrNull { it.name.equals(name, ignoreCase = true) } ?: CAR
    }
}
