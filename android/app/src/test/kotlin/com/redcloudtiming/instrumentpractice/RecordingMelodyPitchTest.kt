package com.redcloudtiming.instrumentpractice

import java.io.File
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sin
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class RecordingMelodyPitchTest {
    @get:Rule val temporary = TemporaryFolder()

    @Test
    fun continuousStereoMelodyKeepsFastNoteAndLeavesPianoOnlyGap() {
        val wav = twoChannelTake()
        val result = RecordingReportWav.analyze(wav, 125.0, 4200.0)
        assertEquals(5.0, result["hopMs"])
        assertEquals(1500L, result["durationMs"])
        val melody = result["melody"] as DoubleArray
        fun within(from: Int, to: Int, midi: Int) =
            (from / 5 until to / 5).all { abs(melody[it] - midi) < .35 }

        assertTrue(within(265, 495, 77))
        assertTrue(within(550, 575, 79))
        assertTrue(within(625, 840, 80))
        assertTrue(within(1120, 1360, 77))
        assertTrue((265 / 5 until 840 / 5).all { melody[it] > 0 })
        assertTrue(melody.slice(920 / 5 until 1050 / 5).all { it == 0.0 })
        val solo = RecordingReportWav.analyze(wav, 125.0, 4200.0, useStereoMelody = false)
        assertEquals(1500L, solo["durationMs"])
        assertTrue(solo["frames"] is DoubleArray && "melody" !in solo)
    }

    @Test
    fun suppressesWeakIntroductionsInADifferentRegisterFromAnEstablishedMelody() {
        val wav = twoChannelTake(pianoLeadIn = true)
        val result = RecordingReportWav.analyze(wav, 125.0, 4200.0)
        val melody = result["melody"] as DoubleArray
        assertTrue(melody.slice(70 / 5 until 220 / 5).all { it == 0.0 })
        assertTrue(melody.slice(270 / 5 until 500 / 5).all { abs(it - 77) < .35 })
    }

    @Test
    fun stereoExcerptPreservesBothChannelsAndUsesFrameTime() {
        val wav = twoChannelTake()
        val excerpt = File(temporary.root, "excerpt.wav")
        val range = RecordingReportWav.Range(300, 400)
        RecordingReportWav.writePlayback(wav, excerpt, listOf(range)) { true }
        val bytes = excerpt.readBytes()
        assertEquals(2.toByte(), bytes[22])
        assertEquals(100L, RecordingReportWav.durationMs(excerpt))
        val from = 44 + 44100 * 300 / 1000 * 4
        val to = 44 + 44100 * 400 / 1000 * 4
        assertTrue(bytes.copyOfRange(44, bytes.size).contentEquals(wav.readBytes().copyOfRange(from, to)))
        RecordingReportWav.writePlayback(wav, excerpt, listOf(range), fadeEdges = true) { true }
        val faded = excerpt.readBytes()
        assertTrue(faded.copyOfRange(44, 48).all { it == 0.toByte() })
        assertTrue(faded.takeLast(4).all { it == 0.toByte() })
    }

    private fun twoChannelTake(pianoLeadIn: Boolean = false): File = RecordingWavWriter(temporary.root).use { writer ->
        writer.setChannels(2)
        val samples = ShortArray(44100 * 3)
        for (frame in 0 until samples.size / 2) {
            val time = frame / 44100.0
            val midi = when {
                time in .24..<.53 -> 77
                time in .53..<.595 -> 79
                time in .595..<.875 -> 80
                time in 1.09..<1.4 -> 77
                else -> null
            }
            val piano = .11 * sin(2 * PI * 262 * time) + .027 * sin(2 * PI * 524 * time)
            val leadIn = if (pianoLeadIn && time in .05..<.23) sin(2 * PI * 329.63 * time) else 0.0
            val flute = if (midi == null) 0.0 else .15 * sin(2 * PI * 440 * 2.0.pow((midi - 69) / 12.0) * time)
            samples[frame * 2] = ((piano + flute * .65 + .045 * leadIn) * 32767).toInt().toShort()
            samples[frame * 2 + 1] = ((piano - flute - .022 * leadIn) * 32767).toInt().toShort()
        }
        writer.write(samples, samples.size)
        checkNotNull(writer.finish())
    }
}
