package com.redcloudtiming.instrumentpractice

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/** Report-only, two-window harmonic pitch candidates. The live tuner has its own detector. */
internal class RecordingReportPitch(
    rate: Int,
    windowSize: Int,
    minHz: Double,
    maxHz: Double
) {
    private val short = Spectrum(rate, windowSize / 2, minHz, maxHz)
    private val long = Spectrum(rate, windowSize, minHz, maxHz)

    fun measure(
        window: ShortArray,
        frames: DoubleArray,
        offset: Int,
        alternatives: DoubleArray,
        alternativeOffset: Int
    ) {
        val quick = short.measure(window)
        val sustained = long.measure(window)
        val choices = quick.map { candidate ->
            val support = sustained.firstOrNull { abs(it.hz / candidate.hz - 1) < .018 }
            if (support == null) candidate.copy(score = candidate.score * .93)
            else Candidate(
                if (support.score >= candidate.score * .85) support.hz else candidate.hz,
                candidate.level,
                max(candidate.score, support.score * .98)
            )
        }.toMutableList()
        for (candidate in sustained) {
            if (choices.none { abs(it.hz / candidate.hz - 1) < .018 }) {
                // A long window can still contain the preceding note at a quick transition.
                choices.add(candidate.copy(score = candidate.score * .88))
            }
        }
        choices.sortByDescending { it.score }
        for ((index, candidate) in choices.take(3).withIndex()) {
            val output = if (index == 0) frames else alternatives
            val start = if (index == 0) offset else alternativeOffset + (index - 1) * 3
            output[start] = candidate.hz
            output[start + 1] = candidate.level
            output[start + 2] = candidate.score
        }
    }

    private data class Candidate(val hz: Double, val level: Double, val score: Double)
    private data class Peak(val hz: Double, val power: Double, val clean: Double)

    private class Spectrum(
        rate: Int,
        private val length: Int,
        private val minHz: Double,
        private val maxHz: Double
    ) {
        private val size = 2048
        private val hzPerBin = rate.toDouble() / size
        private val real = DoubleArray(size)
        private val imaginary = DoubleArray(size)
        private val power = DoubleArray(size / 2)
        private val noise = DoubleArray(power.size)
        private val hann = DoubleArray(length) { .5 - .5 * cos(2 * PI * it / (length - 1)) }
        private val powerScale = 2.0 / (size * hann.sumOf { it * it })
        private val halfPeak = size / length
        private val reverse = IntArray(size) {
            Integer.reverse(it) ushr (32 - Integer.numberOfTrailingZeros(size))
        }
        private val sine = DoubleArray(size / 2) { sin(2 * PI * it / size) }
        private val cosine = DoubleArray(size / 2) { cos(2 * PI * it / size) }
        private val firstBin = (80 / hzPerBin).roundToInt().coerceAtLeast(halfPeak + 1)
        private val lastBin = min((10000 / hzPerBin).roundToInt(), power.size - halfPeak - 1)

        fun measure(window: ShortArray): List<Candidate> {
            val start = (window.size - length) / 2
            real.fill(0.0)
            imaginary.fill(0.0)
            for (i in 0 until length) {
                real[reverse[i]] = window[start + i] * hann[i] / 32768
            }
            transform()
            var total = 0.0
            var strongest = 0.0
            for (bin in firstBin - halfPeak..lastBin + halfPeak) {
                val value = real[bin] * real[bin] + imaginary[bin] * imaginary[bin]
                power[bin] = value
                if (bin in firstBin..lastBin) total += value
                strongest = max(strongest, value)
            }
            if (sqrt(total * powerScale) < .00045) {
                learnBackground()
                return emptyList()
            }
            val peaks = mutableListOf<Peak>()
            for (bin in firstBin..lastBin) {
                val center = power[bin]
                if (center <= strongest * .0015 || center <= power[bin - 1] || center <= power[bin + 1]) continue
                val l = ln(power[bin - 1].coerceAtLeast(1e-25))
                val c = ln(center)
                val r = ln(power[bin + 1].coerceAtLeast(1e-25))
                val offset = (.5 * (l - r) / (l - 2 * c + r)).coerceIn(-.5, .5)
                var area = 0.0
                var clean = 0.0
                for (k in bin - halfPeak..bin + halfPeak) {
                    area += power[k]
                    // Bound the subtraction so a previous burst cannot mask a newly played note.
                    clean += power[k] - min(power[k] * .85, noise[k] * 1.6)
                }
                peaks.add(Peak((bin + offset) * hzPerBin, area, clean))
            }
            peaks.sortByDescending { it.clean }
            val strongestPeaks = peaks.take(14)
            val candidates = mutableListOf<Candidate>()
            for (peak in strongestPeaks.take(6)) {
                for (harmonic in 1..4) {
                    val hz = peak.hz / harmonic
                    if (hz !in minHz..maxHz || candidates.any { abs(it.hz / hz - 1) < .016 }) continue
                    val candidate = evaluate(hz, strongestPeaks, total) ?: continue
                    val similar = candidates.indexOfFirst { abs(it.hz / candidate.hz - 1) < .016 }
                    if (similar < 0) candidates.add(candidate)
                    else if (candidate.score > candidates[similar].score) candidates[similar] = candidate
                }
            }
            candidates.sortByDescending { it.score }
            if ((candidates.firstOrNull()?.score ?: 0.0) < .54) learnBackground()
            return candidates.take(3)
        }

        private fun evaluate(hz: Double, peaks: List<Peak>, total: Double): Candidate? {
            val matched = arrayOfNulls<Peak>(7)
            for (peak in peaks) {
                val harmonic = (peak.hz / hz).roundToInt()
                if (harmonic !in 1..6 || abs(peak.hz - harmonic * hz) > max(8.0, peak.hz * .012)) continue
                if (peak.clean > (matched[harmonic]?.clean ?: 0.0)) matched[harmonic] = peak
            }
            val root = matched[1]?.clean ?: 0.0
            val largest = matched.maxOf { it?.clean ?: 0.0 }
            if (largest == 0.0) return null
            var divisor = 0
            var odd = 0.0
            var energy = 0.0
            var clean = 0.0
            var frequencySum = 0.0
            var weights = 0.0
            for (harmonic in 1..6) {
                val peak = matched[harmonic] ?: continue
                if (peak.clean < largest * if (harmonic == 1) .003 else .012) continue
                divisor = gcd(divisor, harmonic)
                if (harmonic % 2 == 1) odd += peak.clean
                energy += peak.power
                clean += peak.clean
                val weight = sqrt(peak.clean) / sqrt(harmonic.toDouble())
                frequencySum += (peak.hz / harmonic) * weight
                weights += weight
            }
            if (divisor != 1 || weights == 0.0) return null
            val concentration = min(1.0, energy / total * 1.12)
            val emergence = sqrt(clean / energy)
            // A strong partial may suggest an octave above, while a faint subharmonic
            // may suggest one below. Retain both when present for temporal tracking.
            val rootSupport = max(root, odd * .62) / clean
            val score = concentration * emergence * (.74 + .26 * sqrt(rootSupport))
            if (score < .24) return null
            return Candidate(frequencySum / weights, sqrt(energy * powerScale), score)
        }

        private tailrec fun gcd(a: Int, b: Int): Int = if (b == 0) a else gcd(b, a % b)

        private fun learnBackground() {
            for (bin in firstBin - halfPeak..lastBin + halfPeak) {
                val weight = if (power[bin] > noise[bin]) .045 else .14
                noise[bin] += (power[bin] - noise[bin]) * weight
            }
        }

        private fun transform() {
            var width = 2
            while (width <= size) {
                val half = width / 2
                val step = size / width
                for (start in 0 until size step width) {
                    for (i in 0 until half) {
                        val phase = i * step
                        val even = start + i
                        val odd = even + half
                        val r = cosine[phase] * real[odd] + sine[phase] * imaginary[odd]
                        val im = cosine[phase] * imaginary[odd] - sine[phase] * real[odd]
                        real[odd] = real[even] - r
                        imaginary[odd] = imaginary[even] - im
                        real[even] += r
                        imaginary[even] += im
                    }
                }
                width *= 2
            }
        }
    }
}
