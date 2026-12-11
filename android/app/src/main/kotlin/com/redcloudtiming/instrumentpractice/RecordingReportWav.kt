package com.redcloudtiming.instrumentpractice

import java.io.DataInputStream
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

/** Reads the app's PCM WAVs on the same sample clock used for playback. */
internal object RecordingReportWav {
    private const val sourceRate = RecordingWavWriter.sampleRate
    private const val analysisRate = sourceRate / 2
    private const val windowSize = 1024
    private const val hopSize = 256
    private const val frameWidth = 3

    data class Range(val startMs: Int, val endMs: Int)

    private data class Pcm(val channels: Int, val frames: Long) {
        val frameBytes get() = channels * 2
        val durationMs get() = (frames * 1000 + sourceRate - 1) / sourceRate
    }

    fun durationMs(file: File): Long = DataInputStream(file.inputStream().buffered()).use { input ->
        val header = ByteArray(44).also(input::readFully)
        readPcm(header, file.length()).durationMs
    }

    @JvmOverloads
    fun analyze(
        file: File,
        minHz: Double,
        maxHz: Double,
        useStereoMelody: Boolean = true
    ): Map<String, Any> = DataInputStream(file.inputStream().buffered()).use { input ->
        val header = ByteArray(44)
        input.readFully(header)
        val pcm = readPcm(header, file.length())
        if (pcm.channels == 2 && useStereoMelody) {
            return@use mapOf(
                "durationMs" to pcm.durationMs,
                "hopMs" to RecordingMelodyPitch.hopMs,
                "melody" to RecordingMelodyPitch(minHz, maxHz).analyze(input, pcm.frames)
            )
        }
        val samples = pcm.frames
        val frameCount = ((samples - 1) / (2 * hopSize) + 1).toInt()
        val frames = DoubleArray(frameCount * frameWidth)
        val alternatives = DoubleArray(frameCount * frameWidth * 2)
        val sound = DoubleArray(frameCount * 2)
        val window = ShortArray(windowSize)
        val envelope = SoundEnvelope()
        val pitch = RecordingReportPitch(analysisRate, windowSize, minHz, maxHz)
        val highPass = 1 / (1 + 2 * PI * 140 / analysisRate)
        var previousInput = 0.0
        var previousOutput = 0.0
        var remaining = samples
        fun readSample(): Double {
            if (remaining == 0L) return 0.0
            remaining--
            val left = java.lang.Short.reverseBytes(input.readShort()).toInt()
            return if (pcm.channels == 1) left.toDouble()
            else (left + java.lang.Short.reverseBytes(input.readShort())) / 2.0
        }
        fun fillWindow(from: Int) {
            for (index in from until windowSize) {
                val sample = (readSample() + readSample()) / 2.0
                previousOutput = highPass * (previousOutput + sample - previousInput)
                previousInput = sample
                window[index] = previousOutput.toInt().coerceIn(-32768, 32767).toShort()
            }
        }

        fillWindow(windowSize / 2)
        for (frame in 0 until frameCount) {
            envelope.measure(window, sound, frame * 2)
            pitch.measure(window, frames, frame * frameWidth, alternatives, frame * frameWidth * 2)
            if (frame + 1 < frameCount) {
                window.copyInto(window, 0, hopSize)
                fillWindow(windowSize - hopSize)
            }
        }
        mapOf(
            "durationMs" to pcm.durationMs,
            "hopMs" to 1000.0 * hopSize / analysisRate,
            "frames" to frames,
            "alternatives" to alternatives,
            "sound" to sound
        )
    }

    /** Copies ordered, disjoint intervals to one PCM stream on the source sample clock. */
    fun writePlayback(
        file: File, target: File, ranges: List<Range>, fadeEdges: Boolean = false, active: () -> Boolean
    ) {
        RandomAccessFile(file, "r").use { input ->
            val header = ByteArray(44)
            input.readFully(header)
            val pcm = readPcm(header, input.length())
            val frameBytes = pcm.frameBytes
            fun toSample(ms: Int) = ((ms.toLong() * sourceRate + 500) / 1000).coerceAtMost(pcm.frames)

            require(ranges.isNotEmpty())
            var previousEnd = 0
            val intervals = ranges.map { range ->
                require(range.startMs >= previousEnd && range.endMs > range.startMs && range.endMs <= pcm.durationMs)
                previousEnd = range.endMs
                toSample(range.startMs) to toSample(range.endMs)
            }
            val bytes = intervals.sumOf { (start, end) -> (end - start) * frameBytes }
            require(bytes > 0 && bytes + 36 <= 0xffffffffL)
            ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN)
                .putInt(4, (bytes + 36).toInt())
                .putInt(40, bytes.toInt())

            target.outputStream().buffered().use { output ->
                output.write(header)
                val buffer = ByteArray(64 * 1024)
                for ((start, end) in intervals) {
                    input.seek(44 + start * frameBytes)
                    var remaining = (end - start) * frameBytes
                    val fade = if (fadeEdges) minOf(sourceRate * 4L / 1000, (end - start) / 2) else 0
                    var sample = start
                    while (remaining > 0) {
                        check(active())
                        val size = minOf(remaining, buffer.size.toLong()).toInt()
                        input.readFully(buffer, 0, size)
                        val next = sample + size / frameBytes
                        if (fade > 0 && (sample < start + fade || next > end - fade)) {
                            for (index in 0 until size step 2) {
                                val position = sample + index / frameBytes
                                val edge = minOf(position - start, end - position - 1)
                                if (edge < fade) {
                                    val raw = ((buffer[index].toInt() and 0xff) or
                                        (buffer[index + 1].toInt() shl 8)).toShort().toInt()
                                    val faded = (raw * edge / fade).toInt()
                                    buffer[index] = faded.toByte()
                                    buffer[index + 1] = (faded shr 8).toByte()
                                }
                            }
                        }
                        sample = next
                        output.write(buffer, 0, size)
                        remaining -= size
                    }
                }
            }
        }
    }

    private fun readPcm(header: ByteArray, length: Long): Pcm {
        val pcm = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN)
        require(String(header, 0, 4, Charsets.US_ASCII) == "RIFF")
        require(String(header, 8, 8, Charsets.US_ASCII) == "WAVEfmt ")
        require(pcm.getInt(16) == 16 && pcm.getShort(20).toInt() == 1)
        val channels = pcm.getShort(22).toInt()
        require(channels in 1..2 && pcm.getInt(24) == sourceRate)
        val frameBytes = channels * 2
        require(pcm.getShort(32).toInt() == frameBytes)
        require(pcm.getShort(34).toInt() == 16)
        require(String(header, 36, 4, Charsets.US_ASCII) == "data")
        val dataBytes = pcm.getInt(40).toLong() and 0xffffffffL
        require(dataBytes > 0 && dataBytes % frameBytes == 0L && length >= 44 + dataBytes)
        return Pcm(channels, dataBytes / frameBytes)
    }

    /** The shorter, centered hop resolves attacks more precisely than the YIN window. */
    private class SoundEnvelope {
        private val real = DoubleArray(hopSize)
        private val imaginary = DoubleArray(hopSize)
        private val lastSpectrum = DoubleArray(hopSize / 2)
        private val hann = DoubleArray(hopSize) { .5 - .5 * cos(2 * PI * it / (hopSize - 1)) }
        private val reverse = IntArray(hopSize) {
            Integer.reverse(it) ushr (32 - Integer.numberOfTrailingZeros(hopSize))
        }
        private val sine = DoubleArray(hopSize / 2) { sin(2 * PI * it / hopSize) }
        private val cosine = DoubleArray(hopSize / 2) { cos(2 * PI * it / hopSize) }

        fun measure(window: ShortArray, output: DoubleArray, offset: Int) {
            val center = (windowSize - hopSize) / 2
            var sum = 0.0
            var squareSum = 0.0
            for (i in 0 until hopSize) {
                val sample = window[center + i].toDouble() / 32768
                sum += sample
                squareSum += sample * sample
                real[reverse[i]] = sample * hann[i]
            }
            output[offset] = sqrt(max(0.0, squareSum / hopSize - (sum / hopSize) * (sum / hopSize)))
            imaginary.fill(0.0)

            var size = 2
            while (size <= hopSize) {
                val half = size / 2
                for (start in 0 until hopSize step size) {
                    for (i in 0 until half) {
                        val phase = i * (hopSize / size)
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
                size *= 2
            }

            var growth = 0.0
            var scale = 0.0
            for (i in 1 until lastSpectrum.size) {
                val magnitude = sqrt(real[i] * real[i] + imaginary[i] * imaginary[i])
                growth += max(0.0, magnitude - lastSpectrum[i])
                scale += max(magnitude, lastSpectrum[i])
                lastSpectrum[i] = magnitude
            }
            output[offset + 1] = if (scale > 0) growth / scale else 0.0
        }
    }
}
