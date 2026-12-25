package dev.holdfast.holdfast.car

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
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
            val road = max(contrast(look.route, look.land), contrast(look.routeCasing, look.land))
            assertTrue("$name: the road: $road", road >= 3)
            assertTrue("$name: names", contrast(look.text, look.halo) >= 7)
        }
    }

    @Test
    fun `an unknown theme is the usual one`() {
        assertEquals(CarTheme.GRAPHITE, CarTheme.of(null))
        assertEquals(CarTheme.GRAPHITE, CarTheme.of("aurora"))
        assertEquals(CarTheme.FOREST, CarTheme.of("forest"))
    }

    private companion object {
        const val WHITE = 0xFFFFFFFF.toInt()
    }
}
