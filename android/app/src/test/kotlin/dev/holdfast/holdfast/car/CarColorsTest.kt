package dev.holdfast.holdfast.car

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/** Everything in the car can be read at a glance, in every theme. */
class CarColorsTest {
    /** Contrast as WCAG measures it: from 1 (the same) to 21 (black on white). */
    private fun contrast(a: Int, b: Int): Double {
        fun light(color: Int): Double {
            fun part(shift: Int): Double {
                val v = (color shr shift and 0xFF) / 255.0
                return if (v <= 0.04045) v / 12.92 else ((v + 0.055) / 1.055).pow(2.4)
            }
            return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
        }
        val (x, y) = light(a) to light(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private val looks = CarTheme.entries.flatMap { listOf("$it by day" to it.day, "$it after dark" to it.dusk) }

    @Test
    fun `the car's white words can be read on every card`() {
        for ((name, look) in looks) {
            for (state in CarNow.State.entries) {
                val contrast = contrast(WHITE, look.card(state))
                assertTrue("$name, $state: $contrast", contrast >= 4.5)
            }
        }
    }

    @Test
    fun `what is on a button can be read`() {
        for ((name, look) in looks + ("night vision" to CarTheme.nightVision)) {
            val contrast = contrast(look.onButton, look.button)
            assertTrue("$name: $contrast", contrast >= 4.5)
        }
    }

    @Test
    fun `green has white on it, never black`() {
        for (look in listOf(CarTheme.FOREST.day, CarTheme.FOREST.dusk)) assertEquals(WHITE, look.onButton)
    }

    @Test
    fun `your road and the names stand out from the ground`() {
        for ((name, look) in looks) {
            assertTrue("$name: the road's edge", contrast(look.route, look.routeCasing) >= 3)
            assertTrue("$name: the road's edge far away", contrast(look.routeFar, look.routeCasing) >= 3)
            // It crosses all of these, and either it or its edge has to stand out.
            val grounds = mapOf("land" to look.land, "parks" to look.green, "streets" to look.street, "roads" to look.road, "motorways" to look.highway)
            for ((ground, color) in grounds) for (route in listOf(look.route, look.routeFar)) {
                val road = max(contrast(route, color), contrast(look.routeCasing, color))
                assertTrue("$name: the road on $ground: $road", road >= 3)
            }
            assertTrue("$name: names", contrast(look.text, look.halo) >= 7)
        }
    }

    @Test
    fun `an unknown theme is the usual one`() {
        assertEquals(CarTheme.SUNNY, CarTheme.of(null))
        assertEquals(CarTheme.SUNNY, CarTheme.of("aurora"))
        assertEquals("what Sunny took the place of", CarTheme.SUNNY, CarTheme.of("vivid"))
        assertEquals(CarTheme.FOREST, CarTheme.of("forest"))
    }

    /** The cards to choose from, on the phone, show what the car will. */
    @Test
    fun `the phone knows the same themes, in the same colours`() {
        val phone = File("../../lib/car/car_theme.dart").readText().replace("\r", "")
        val names = Regex("^  (\\w+)\\(\n    '", RegexOption.MULTILINE).findAll(phone).map { it.groupValues[1] }.toList()
        assertEquals(CarTheme.entries.map { it.name.lowercase() }, names)
        for (theme in CarTheme.entries) for ((look, car) in listOf("day" to theme.day, "dusk" to theme.dusk)) {
            val block = phone.substringAfter("\n  ${theme.name.lowercase()}(\n").substringAfter("    $look: (\n").substringBefore("    ),\n")
            val card = Regex("(\\w+): Color\\(0x(\\w{8})\\)").findAll(block).associate { it.groupValues[1] to it.groupValues[2].toLong(16).toInt() }
            val colors = with(car) {
                mapOf(
                    "land" to land, "green" to green, "water" to water, "street" to street, "streetEdge" to streetEdge,
                    "mainRoad" to road, "highway" to highway, "highwayEdge" to highwayEdge, "road" to route, "roadFar" to routeFar,
                    "edge" to routeCasing, "card" to this.card, "button" to button, "onButton" to onButton,
                )
            }
            assertEquals("$theme, $look", colors, card)
        }
    }

    private companion object {
        const val WHITE = 0xFFFFFFFF.toInt()
    }
}
