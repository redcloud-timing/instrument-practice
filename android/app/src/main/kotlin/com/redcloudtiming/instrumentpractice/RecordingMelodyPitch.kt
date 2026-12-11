package com.redcloudtiming.instrumentpractice

import java.io.DataInputStream
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

/** Tracks one flute melody in a stereo import. All positions are on the WAV clock. */
internal class RecordingMelodyPitch(minHz: Double, maxHz: Double) {
    companion object {
        const val hopMs = 5.0
        private const val rate = 12_000
        private const val hop = 60
        private const val longWindow = 552
        private const val shortWindow = 324
        private const val fftSize = 2048
        private const val blockFrames = 12_000
        private const val lookAhead = 80
        private const val absent = -100f

        private fun midi(hz: Double) = 69 + 12 * ln(hz / 440) / ln(2.0)
    }

    private val firstNote = max(59, ceil(midi(minHz) - .67).toInt())
    private val lastNote = min(99, floor(midi(maxHz) + .67).toInt())
    private val noteCount = (lastNote - firstNote + 1).coerceAtLeast(0)
    private val silence = noteCount
    private val stateCount = noteCount + 1

    /** MIDI pitches with fractional semitones, zero where the flute is unsupported. */
    fun analyze(input: DataInputStream, sourceFrames: Long): DoubleArray {
        val count = ((sourceFrames * 200 + RecordingWavWriter.sampleRate - 1) /
            RecordingWavWriter.sampleRate).toInt()
        val melody = DoubleArray(count)
        if (noteCount == 0) return melody
        val support = FloatArray(count)
        val window = StereoWindow(input, sourceFrames)
        val spectrum = Spectrum()
        val capacity = min(count, blockFrames + lookAhead)
        val scores = FloatArray(capacity * noteCount)
        val pitches = ShortArray(scores.size)
        val parents = ByteArray(capacity * stateCount)
        val strengths = FloatArray(capacity)
        val route = IntArray(capacity)
        val costs = DoubleArray(stateCount * stateCount) { index ->
            val from = index / stateCount
            val to = index % stateCount
            val distance = abs(from - to)
            when {
                from == to -> 0.0
                from == silence || to == silence -> 21.12
                else -> (9 + min(distance, 12) * 1.4 + if (distance == 12) 12 else 0) * 1.32
            }
        }
        var previous = DoubleArray(stateCount)
        var next = DoubleArray(stateCount)
        var retained = 0
        var written = 0
        var entering = silence
        while (written < count) {
            val frames = min(capacity, count - written)
            for (frame in retained until frames) {
                spectrum.measure(window, scores, pitches, frame * noteCount)
                window.advance()
            }
            for (frame in 0 until frames) {
                val offset = frame * noteCount
                var strongest = absent
                for (key in 0 until noteCount) strongest = max(strongest, scores[offset + key])
                strengths[frame] = strongest
            }
            strengths.sort(0, frames)
            val gate = -46.5 + ((strengths[(frames - 1) * 7 / 10] + 26) * .35).coerceIn(-9.0, 4.0)
            previous.fill(Double.NEGATIVE_INFINITY)
            previous[entering] = 0.0
            for (frame in 0 until frames) {
                val at = frame * noteCount
                for (state in 0 until stateCount) {
                    val emission = if (state == silence) 0.0 else {
                        val center = scores[at + state]
                        val before = scores[max(0, at - noteCount) + state]
                        val after = scores[min((frames - 1) * noteCount, at + noteCount) + state]
                        (max(min(center, before), min(max(center, before), after)) - gate)
                    }
                    var best = Double.NEGATIVE_INFINITY
                    var parent = silence
                    for (prior in 0 until stateCount) {
                        val candidate = previous[prior] - costs[prior * stateCount + state]
                        if (candidate > best) {
                            best = candidate
                            parent = prior
                        }
                    }
                    next[state] = best + emission
                    parents[frame * stateCount + state] = parent.toByte()
                }
                val swap = previous
                previous = next
                next = swap
            }
            val lastBlock = written + frames == count
            val committed = if (lastBlock) frames else blockFrames
            var state = (0 until stateCount).maxBy { index ->
                previous[index] - if (lastBlock) costs[index * stateCount + silence] else 0.0
            }
            for (frame in frames - 1 downTo 0) {
                route[frame] = state
                state = parents[frame * stateCount + state].toInt()
            }
            resolveBriefExcursions(route, scores, frames)
            entering = route[committed - 1]
            for (frame in 0 until committed) {
                val note = route[frame]
                if (note != silence) {
                    val index = frame * noteCount + note
                    melody[written + frame] = pitches[index] / 100.0
                    support[written + frame] = (scores[index] - gate).toFloat()
                }
            }
            retained = frames - committed
            scores.copyInto(scores, 0, committed * noteCount, frames * noteCount)
            pitches.copyInto(pitches, 0, committed * noteCount, frames * noteCount)
            written += committed
        }
        trimWeakPhraseEdges(melody, support)
        smooth(melody)
        return melody
    }

    /** During an entrance or a release, accompaniment can win until the flute
     * establishes a note. Keep the soft edge of that same measured note. */
    private fun trimWeakPhraseEdges(melody: DoubleArray, support: FloatArray) {
        val phraseGap = 50
        val searchEdge = 160
        var start = 0
        while (start < melody.size) {
            if (melody[start] == 0.0) {
                start++
                continue
            }
            var last = start
            var next = start + 1
            while (next < melody.size && next - last < phraseGap) {
                if (melody[next] > 0) last = next
                next++
            }
            val end = last + 1
            val entrance = (start until min(start + searchEdge, end - 4)).firstOrNull { frame ->
                (frame until frame + 5).all {
                    melody[it] > 0 && support[it] >= 8.5f && abs(melody[it] - melody[frame]) < .8
                }
            }
            val release = (max(start + 4, end - searchEdge) until end).lastOrNull { frame ->
                (frame - 4..frame).all {
                    melody[it] > 0 && support[it] >= 8.5f && abs(melody[it] - melody[frame]) < .8
                }
            }
            if (entrance != null) {
                val pitch = melody[entrance]
                var edge = entrance
                while (edge > start && abs(melody[edge - 1] - pitch) <= 1.1) edge--
                if ((start until edge).any { melody[it] > 0 && abs(melody[it] - pitch) >= 5 } &&
                    (start until edge).none { support[it] >= 8.5f }
                ) {
                    melody.fill(0.0, start, edge)
                }
            }
            if (release != null) {
                val pitch = melody[release]
                var edge = release + 1
                while (edge < end && abs(melody[edge] - pitch) <= 1.1) edge++
                if ((edge until end).any { melody[it] > 0 && abs(melody[it] - pitch) >= 3.5 } &&
                    (edge until end).count { support[it] >= 5.5f } * 3 < end - edge &&
                    (edge until end).none { support[it] >= 9.5f }
                ) {
                    melody.fill(0.0, edge, end)
                }
            }
            start = next
        }
    }

    // A weak brief leap often belongs to a competing harmonic or accompaniment
    // ridge. Keep real ornaments when the neighboring pitches cannot explain it.
    private fun resolveBriefExcursions(route: IntArray, scores: FloatArray, frames: Int) {
        var start = 0
        while (start < frames) {
            val note = route[start]
            var end = start + 1
            while (end < frames && route[end] == note) end++
            if (start > 0 && end < frames && note != silence && end - start <= 22) {
                val before = route[start - 1]
                val after = route[end]
                val low = min(before, after)
                val high = max(before, after)
                if (high != silence && high - low <= 3 && (note <= low - 5 || note >= high + 5)) {
                    var closeFrames = 0
                    var loss = 0.0
                    var balance = 0.0
                    var bestBalance = 0.0
                    var split = start
                    for (frame in start until end) {
                        val offset = frame * noteCount
                        val left = scores[offset + before]
                        val right = scores[offset + after]
                        val difference = scores[offset + note] - max(left, right)
                        if (difference < 9) closeFrames++
                        loss += max(0f, difference)
                        balance += left - right
                        if (balance > bestBalance) {
                            bestBalance = balance
                            split = frame + 1
                        }
                    }
                    if (closeFrames * 5 >= (end - start) * 4 && loss <= (end - start) * 5.5) {
                        route.fill(before, start, split)
                        route.fill(after, split, end)
                    }
                }
            }
            start = end
        }
    }

    private fun smooth(melody: DoubleArray) {
        var before = 0.0
        for (i in melody.indices) {
            val current = melody[i]
            val after = melody.getOrElse(i + 1) { 0.0 }
            if (before > 0 && current > 0 && after > 0 &&
                maxOf(before, current, after) - minOf(before, current, after) < .42
            ) {
                melody[i] = max(min(current, before), min(max(current, before), after))
            }
            before = current
        }
        var i = 1
        while (i < melody.lastIndex) {
            if (melody[i] > 0 || melody[i - 1] == 0.0) {
                i++
                continue
            }
            val start = i
            while (i < melody.size && melody[i] == 0.0) i++
            if (i == melody.size || i - start > 7) continue
            val left = melody[start - 1]
            val right = melody[i]
            if (abs(left - right) > .36) continue
            for (point in start until i) {
                melody[point] = left + (right - left) * (point - start + 1) / (i - start + 1)
            }
        }
    }

    /** Area resampling preserves stereo and the fractional WAV position across hops. */
    private class StereoWindow(private val input: DataInputStream, private var remaining: Long) {
        val mid = FloatArray(longWindow)
        val side = FloatArray(longWindow)
        private var available = 0
        private var left = 0
        private var right = 0

        init {
            fill(longWindow / 2)
        }

        fun advance() {
            mid.copyInto(mid, 0, hop)
            side.copyInto(side, 0, hop)
            fill(longWindow - hop)
        }

        private fun fill(from: Int) {
            // Each output spans 147 units and each source sample spans 40.
            val outputWidth = RecordingWavWriter.sampleRate / 300
            val inputWidth = rate / 300
            val scale = 1f / (2 * 32768 * outputWidth)
            for (i in from until longWindow) {
                var unfilled = outputWidth
                var leftSum = 0
                var rightSum = 0
                while (unfilled > 0) {
                    if (available == 0) {
                        if (remaining == 0L) break
                        remaining--
                        left = java.lang.Short.reverseBytes(input.readShort()).toInt()
                        right = java.lang.Short.reverseBytes(input.readShort()).toInt()
                        available = inputWidth
                    }
                    val use = min(unfilled, available)
                    leftSum += left * use
                    rightSum += right * use
                    available -= use
                    unfilled -= use
                }
                mid[i] = (leftSum + rightSum) * scale
                side[i] = (leftSum - rightSum) * scale
            }
        }
    }

    private inner class Spectrum {
        private val real = DoubleArray(fftSize)
        private val imaginary = DoubleArray(fftSize)
        private val reverse = IntArray(fftSize) {
            Integer.reverse(it) ushr (32 - Integer.numberOfTrailingZeros(fftSize))
        }
        private val cosine = DoubleArray(fftSize / 2) { cos(2 * PI * it / fftSize) }
        private val sine = DoubleArray(fftSize / 2) { sin(2 * PI * it / fftSize) }
        private val quick = window(shortWindow)
        private val sustained = window(longWindow)
        private val combinedDb = DoubleArray(fftSize / 2)
        private val midPower = DoubleArray(fftSize / 2)
        private val sidePower = DoubleArray(fftSize / 2)
        private val binHz = rate.toDouble() / fftSize
        private val binMidi = DoubleArray(combinedDb.size) { midi(max(1, it) * binHz) }
        private val firstPeak = (1 until binMidi.size).first { binMidi[it] > firstNote - 1 }
        private val lastPeak = (firstPeak until binMidi.size).last { binMidi[it] < lastNote + 1 }
        private val best = DoubleArray(noteCount)
        private val chosen = ShortArray(noteCount)

        private fun window(size: Int): DoubleArray {
            val weights = DoubleArray(size) { .5 - .5 * cos(2 * PI * it / size) }
            val sum = weights.sum()
            return DoubleArray(size) { weights[it] / sum }
        }

        fun measure(input: StereoWindow, scores: FloatArray, pitches: ShortArray, offset: Int) {
            peaks(input, sustained)
            for (key in 0 until noteCount) {
                scores[offset + key] = best[key].toFloat()
                pitches[offset + key] = chosen[key]
            }
            peaks(input, quick)
            for (key in 0 until noteCount) {
                if (best[key] - 2.3 > scores[offset + key]) {
                    scores[offset + key] = (best[key] - 2.3).toFloat()
                    pitches[offset + key] = chosen[key]
                }
            }
        }

        private fun peaks(input: StereoWindow, window: DoubleArray) {
            real.fill(0.0)
            imaginary.fill(0.0)
            val start = (longWindow - window.size) / 2
            for (i in window.indices) {
                real[reverse[i]] = input.mid[start + i] * window[i]
                imaginary[reverse[i]] = input.side[start + i] * window[i]
            }
            transform()
            for (bin in 1 until combinedDb.size) {
                val other = fftSize - bin
                val middleReal = (real[bin] + real[other]) * .5
                val middleImaginary = (imaginary[bin] - imaginary[other]) * .5
                val sideReal = (imaginary[bin] + imaginary[other]) * .5
                val sideImaginary = (real[other] - real[bin]) * .5
                midPower[bin] = middleReal * middleReal + middleImaginary * middleImaginary
                sidePower[bin] = sideReal * sideReal + sideImaginary * sideImaginary
                combinedDb[bin] = db(sidePower[bin] + .10 * midPower[bin])
            }
            best.fill(absent.toDouble())
            chosen.fill(0)
            for (bin in firstPeak..lastPeak) {
                val level = combinedDb[bin]
                val left = combinedDb[bin - 1]
                val right = combinedDb[bin + 1]
                if (level < -76 || level < left || level <= right) continue
                val adjustment = (.5 * (left - right) / (left - 2 * level + right)).coerceIn(-.5, .5)
                val frequency = (bin + adjustment) * binHz
                val actual = midi(frequency)
                val harmonic = at(frequency * 2)
                val valley = max(at(frequency / 1.10957), at(frequency * 1.10957))
                val emergence = db(sidePower[bin]) - db(midPower[bin])
                val rank = level + .13 * (harmonic - level + 16).coerceIn(-15.0, 12.0) +
                    .25 * (emergence + 3).coerceIn(-14.0, 9.0) +
                    .22 * (level - valley).coerceIn(-12.0, 12.0)
                val lower = floor(actual).toInt()
                for (note in max(firstNote, lower)..min(lastNote, lower + 1)) {
                    val distance = abs(actual - note)
                    if (distance > .67) continue
                    val penalty = 1.0 * max(0, 71 - note) + .20 * max(0, note - 90)
                    val score = rank - penalty - 1.5 * distance
                    val key = note - firstNote
                    if (score <= best[key]) continue
                    best[key] = score
                    chosen[key] = (actual * 100).roundToInt().toShort()
                }
            }
        }

        private fun at(hz: Double): Double {
            val position = (hz / binHz).coerceIn(1.0, combinedDb.size - 2.0)
            val bin = position.toInt()
            return combinedDb[bin] + (combinedDb[bin + 1] - combinedDb[bin]) * (position - bin)
        }

        private fun db(power: Double) = 4.342944819 * ln(max(1e-14, power))

        private fun transform() {
            var size = 2
            while (size <= fftSize) {
                val half = size / 2
                val step = fftSize / size
                for (start in 0 until fftSize step size) {
                    for (i in 0 until half) {
                        val even = start + i
                        val odd = even + half
                        val phase = i * step
                        val r = cosine[phase] * real[odd] + sine[phase] * imaginary[odd]
                        val im = cosine[phase] * imaginary[odd] - sine[phase] * real[odd]
                        real[odd] = real[even] - r
                        imaginary[odd] = imaginary[even] - im
                        real[even] += r
                        imaginary[even] += im
                    }
                }
                size *= 2
            }
        }
    }
}
