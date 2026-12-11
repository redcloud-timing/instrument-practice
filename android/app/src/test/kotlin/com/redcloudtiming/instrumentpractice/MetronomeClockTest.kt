package com.redcloudtiming.instrumentpractice

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import kotlin.math.roundToLong

class MetronomeClockTest {
    private val pattern = MetronomeClock.Pattern(
        session = 1,
        bpm = 120,
        roles = listOf(listOf("downbeat", "subdivision"), listOf("subdivision")),
        style = "classic",
        vibrate = false,
        ramp = null
    )

    @Test
    fun repeatedTempoEditsKeepThePendingTickAndFinishTheCurrentBeat() {
        val clock = MetronomeClock(pattern, 0)
        assertEquals(120, clock.advance(0).bpm)
        for (bpm in 121..150) clock.pattern = pattern.copy(bpm = bpm)
        assertEquals(250.0, clock.nextAt, .01)

        val subdivision = clock.advance(250)
        assertEquals(1, subdivision.subdivision)
        assertEquals(120, subdivision.bpm)
        assertEquals(500.0, clock.nextAt, .01)

        val nextBeat = clock.advance(500)
        assertEquals(2, nextBeat.beat)
        assertEquals(150, nextBeat.bpm)
        assertEquals(900.0, clock.nextAt, .01)
    }

    @Test
    fun rampCountsCompleteBarsAndHoldsAtTheExactTarget() {
        val ramp = MetronomeClock.Ramp(1, 60, 72, 5, 2)
        val clock = MetronomeClock(pattern.copy(bpm = 60, ramp = ramp), 0)
        val barTempos = List(24) { clock.advance(clock.nextAt.roundToLong()) }
            .filter { it.beat == 1 && it.subdivision == 0 }
            .map { it.bpm }

        assertEquals(listOf(60, 60, 65, 65, 70, 70, 72, 72), barTempos)
    }

    @Test
    fun enablingARampDuringPlaybackWaitsForTheNextBar() {
        val clock = MetronomeClock(pattern, 0)
        clock.advance(0)
        clock.pattern = pattern.copy(ramp = MetronomeClock.Ramp(4, 60, 80, 5, 1))
        assertNull(clock.advance(250).rampId)
        assertEquals(120, clock.advance(500).bpm)

        val firstRampBeat = clock.advance(1000)
        assertEquals(1, firstRampBeat.beat)
        assertEquals(60, firstRampBeat.bpm)
        assertEquals(4, firstRampBeat.rampId)

        clock.pattern = pattern.copy(bpm = 90)
        assertEquals(60, clock.advance(1500).bpm)
        val manualBeat = clock.advance(2000)
        assertEquals(90, manualBeat.bpm)
        assertNull(manualBeat.rampId)
    }
}
