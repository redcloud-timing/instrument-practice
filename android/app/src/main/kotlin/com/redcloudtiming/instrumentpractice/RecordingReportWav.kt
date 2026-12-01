package com.redcloudtiming.instrumentpractice

import java.io.DataInputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Reads the mono PCM WAV files written by PitchTracker without loading the audio into memory. */
internal object RecordingReportWav {
    private const val sourceRate = 44100
    private const val analysisRate = sourceRate / 2
    private const val windowSize = 1024
    private const val hopSize = 256
    private const val frameWidth = 3

    fun analyze(
        file: File,
        measure: (ShortArray, Int, Int, DoubleArray, Int) -> Unit
    ): Map<String, Any> = DataInputStream(file.inputStream().buffered()).use { input ->
        val header = ByteArray(44)
        input.readFully(header)
        val pcm = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN)
        require(String(header, 0, 4, Charsets.US_ASCII) == "RIFF")
        require(String(header, 8, 8, Charsets.US_ASCII) == "WAVEfmt ")
        require(pcm.getInt(16) == 16 && pcm.getShort(20).toInt() == 1)
        require(pcm.getShort(22).toInt() == 1 && pcm.getInt(24) == sourceRate)
        require(pcm.getShort(34).toInt() == 16)
        require(String(header, 36, 4, Charsets.US_ASCII) == "data")
        val dataBytes = pcm.getInt(40).toLong() and 0xffffffffL
        require(dataBytes > 0 && dataBytes % 2 == 0L && file.length() >= 44 + dataBytes)

        val samples = dataBytes / 2
        val durationMs = (samples * 1000 + sourceRate - 1) / sourceRate
        val frameCount = ((samples - 1) / (2 * hopSize) + 1).toInt()
        val frames = DoubleArray(frameCount * frameWidth)
        val window = ShortArray(windowSize)
        var remaining = samples
        fun readSample(): Int {
            if (remaining == 0L) return 0
            remaining--
            return java.lang.Short.reverseBytes(input.readShort()).toInt()
        }
        fun fillWindow(from: Int) {
            for (index in from until windowSize) {
                window[index] = ((readSample() + readSample()) / 2).toShort()
            }
        }

        fillWindow(windowSize / 2)
        for (frame in 0 until frameCount) {
            measure(window, windowSize, analysisRate, frames, frame * frameWidth)
            if (frame + 1 < frameCount) {
                window.copyInto(window, 0, hopSize)
                fillWindow(windowSize - hopSize)
            }
        }
        mapOf(
            "durationMs" to durationMs,
            "hopMs" to 1000.0 * hopSize / analysisRate,
            "frames" to frames
        )
    }
}
