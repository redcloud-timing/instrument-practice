package com.redcloudtiming.instrumentpractice

import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import java.io.File
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

internal class PitchTracker(
    private val onReading: (Map<String, Any>) -> Unit,
    private val recordingsDir: File,
    private val onInterrupted: () -> Unit
) {
    private val sampleRate = RecordingWavWriter.sampleRate
    @Volatile
    private var windowSize = 2048
    @Volatile
    private var overlapRatio = 0.5
    @Volatile
    private var minFrequency = 80.0
    @Volatile
    private var maxFrequency = 2200.0

    @Volatile
    private var running = false

    private var worker: Thread? = null
    private var recorder: AudioRecord? = null
    private var wav: RecordingWavWriter? = null

    fun setFrequencyRange(minFrequency: Double, maxFrequency: Double) {
        val lowerBound = 80.0
        val upperBound = 2600.0
        val low = minFrequency.coerceIn(lowerBound, upperBound)
        val high = maxFrequency.coerceIn(lowerBound, upperBound)
        val cleanLow = min(low, high)
        val cleanHigh = max(low, high)
        if (cleanHigh - cleanLow < 50.0) {
            this.minFrequency = cleanLow
            this.maxFrequency = (cleanLow + 50.0).coerceAtMost(upperBound)
            return
        }
        this.minFrequency = cleanLow
        this.maxFrequency = cleanHigh
    }

    fun setWindowSize(size: Int) {
        windowSize = size.coerceIn(1024, 8192)
    }

    fun setOverlapRatio(ratio: Double) {
        overlapRatio = ratio.coerceIn(0.0, 0.75)
    }

    fun start() {
        check(wav == null)
        val file = RecordingWavWriter(recordingsDir)
        wav = file
        try {
            resume()
        } catch (error: Exception) {
            wav = null
            file.close()
            throw error
        }
    }

    @Suppress("MissingPermission")
    fun resume() {
        if (running) return
        val output = checkNotNull(wav)
        val size = windowSize
        val hopSize = max(1, (size * (1.0 - overlapRatio)).toInt())
        val minBuffer = AudioRecord.getMinBufferSize(
            sampleRate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT
        )
        check(minBuffer > 0) { "无法初始化麦克风。" }
        val input = AudioRecord(
            MediaRecorder.AudioSource.MIC, sampleRate, AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT, max(minBuffer, size * 2)
        )
        try {
            check(input.state == AudioRecord.STATE_INITIALIZED) { "麦克风不可用。" }
            input.startRecording()
            check(input.recordingState == AudioRecord.RECORDSTATE_RECORDING) { "麦克风未能开始录音。" }
        } catch (error: RuntimeException) {
            input.release()
            throw error
        }
        recorder = input
        running = true
        worker = Thread({
            val window = ShortArray(size)
            val buffer = ShortArray(hopSize)
            var buffered = 0
            try {
                while (running) {
                    val count = input.read(buffer, 0, min(hopSize, size - buffered))
                    if (!running) break
                    check(count > 0) { "麦克风采集已中断。" }
                    output.write(buffer, count)
                    buffer.copyInto(window, buffered, 0, count)
                    buffered += count
                    if (buffered == size) {
                        onReading(analyze(window, size, output.samplesWritten - size / 2))
                        window.copyInto(window, 0, hopSize, size)
                        buffered = size - hopSize
                    }
                }
            } catch (_: Exception) {
                if (running) onInterrupted()
            }
        }, "FlutePitchTraceTracker").apply { start() }
    }

    fun pause() {
        running = false
        val input = recorder
        runCatching { input?.stop() }
        worker?.join()
        worker = null
        input?.release()
        recorder = null
    }

    fun stop(): String? {
        pause()
        val file = wav.also { wav = null } ?: return null
        return file.use { it.finish()?.absolutePath }
    }

    private fun analyze(buffer: ShortArray, read: Int, centerSample: Int): Map<String, Any> {
        val output = DoubleArray(3)
        measurePitch(buffer, read, sampleRate, output, 0)
        return reading(output[0], output[1], output[2], centerSample)
    }

    private fun measurePitch(
        buffer: ShortArray, read: Int, rate: Int, output: DoubleArray, offset: Int,
        minimumAmplitude: Double = 0.006
    ) {
        var sum = 0.0
        for (i in 0 until read) {
            sum += buffer[i].toDouble()
        }
        val mean = sum / read

        val samples = DoubleArray(read)
        var energy = 0.0
        for (i in 0 until read) {
            val sample = (buffer[i].toDouble() - mean) / Short.MAX_VALUE
            samples[i] = sample
            energy += sample * sample
        }

        val amplitude = sqrt(energy / read)
        output[offset + 1] = amplitude
        if (amplitude < minimumAmplitude) return

        val minLag = max(2, (rate / maxFrequency).toInt())
        val maxLag = min(read - 2, (rate / minFrequency).toInt())
        if (maxLag <= minLag + 2) return
        val detected = detectFundamentalLag(samples, read, minLag, maxLag) ?: return
        output[offset] = rate / detected.lag
        output[offset + 2] = detected.clarity
    }

    private data class PitchLagResult(
        val lag: Double,
        val clarity: Double
    )

    private fun detectFundamentalLag(
        samples: DoubleArray,
        read: Int,
        minLag: Int,
        maxLag: Int
    ): PitchLagResult? {
        val yin = DoubleArray(maxLag + 1)
        for (lag in 1..maxLag) {
            var difference = 0.0
            val length = read - lag
            for (i in 0 until length) {
                val delta = samples[i] - samples[i + lag]
                difference += delta * delta
            }
            yin[lag] = difference
        }

        var cumulative = 0.0
        var bestLag = minLag
        var bestValue = Double.MAX_VALUE
        for (lag in 1..maxLag) {
            cumulative += yin[lag]
            yin[lag] = if (cumulative > 0.0) {
                yin[lag] * lag / cumulative
            } else {
                1.0
            }
            if (lag >= minLag && yin[lag] < bestValue) {
                bestLag = lag
                bestValue = yin[lag]
            }
        }

        val threshold = 0.18
        var selectedLag = 0
        var lag = minLag
        while (lag <= maxLag) {
            if (yin[lag] < threshold) {
                selectedLag = lag
                while (selectedLag + 1 <= maxLag &&
                    yin[selectedLag + 1] < yin[selectedLag]
                ) {
                    selectedLag++
                }
                break
            }
            lag++
        }

        if (selectedLag == 0) {
            if (bestValue > 0.32) return null
            selectedLag = bestLag
        }

        val clarity = (1.0 - yin[selectedLag]).coerceIn(0.0, 1.0)
        if (clarity < 0.52) return null

        return PitchLagResult(refineYinLag(yin, selectedLag), clarity)
    }

    private fun refineYinLag(yin: DoubleArray, lag: Int): Double {
        if (lag <= 1 || lag >= yin.size - 2) return lag.toDouble()

        val left = yin[lag - 1]
        val center = yin[lag]
        val right = yin[lag + 1]
        val denominator = left - 2 * center + right

        if (abs(denominator) < 1e-9) return lag.toDouble()

        val offset = 0.5 * (left - right) / denominator
        return lag + offset.coerceIn(-0.5, 0.5)
    }

    private fun reading(
        frequency: Double,
        amplitude: Double,
        clarity: Double,
        centerSample: Int
    ): Map<String, Any> {
        return mapOf(
            "frequency" to frequency,
            "amplitude" to amplitude,
            "clarity" to clarity,
            "timestampMillis" to System.currentTimeMillis(),
            "recordingPositionMs" to centerSample * 1000L / sampleRate,
            "recordedThroughMs" to (wav?.samplesWritten ?: 0) * 1000L / sampleRate
        )
    }

}
