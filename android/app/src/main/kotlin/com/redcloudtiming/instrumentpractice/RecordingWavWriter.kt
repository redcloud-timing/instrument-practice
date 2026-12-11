package com.redcloudtiming.instrumentpractice

import java.io.File
import java.io.RandomAccessFile
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

/** Writes 44.1 kHz PCM WAVs, mono by default and stereo for stereo imports. */
internal class RecordingWavWriter(directory: File) : AutoCloseable {
    companion object {
        const val sampleRate = 44100
    }

    private val target = File(directory, recordingName())
    private val partial = File(directory, "${target.name}.part")
    private val output: RandomAccessFile
    private var bytes = ByteArray(0)
    private var closed = false
    var samplesWritten = 0
        private set
    private var channels = 1

    init {
        check(directory.isDirectory || directory.mkdirs()) { "无法创建录音目录。" }
        output = RandomAccessFile(partial, "rw")
        output.seek(44)
    }

    fun setChannels(count: Int) {
        require(count in 1..2 && samplesWritten == 0)
        channels = count
    }

    fun write(samples: ShortArray, count: Int) {
        require(count % channels == 0)
        check(samplesWritten.toLong() + count <= (0xffff_ffffL - 36) / 2) { "录音超过 WAV 容量。" }
        if (bytes.size < count * 2) bytes = ByteArray(count * 2)
        for (i in 0 until count) {
            val value = samples[i].toInt()
            bytes[i * 2] = value.toByte()
            bytes[i * 2 + 1] = (value shr 8).toByte()
        }
        output.write(bytes, 0, count * 2)
        samplesWritten += count
    }

    fun finish(): File? {
        if (samplesWritten == 0) return null
        val dataLength = samplesWritten * 2
        output.seek(0)
        output.writeBytes("RIFF")
        output.writeInt(Integer.reverseBytes(dataLength + 36))
        output.writeBytes("WAVEfmt ")
        output.writeInt(Integer.reverseBytes(16))
        output.writeShort(0x0100) // PCM
        output.writeShort(java.lang.Short.reverseBytes(channels.toShort()).toInt())
        output.writeInt(Integer.reverseBytes(sampleRate))
        output.writeInt(Integer.reverseBytes(sampleRate * channels * 2))
        output.writeShort(java.lang.Short.reverseBytes((channels * 2).toShort()).toInt())
        output.writeShort(0x1000)
        output.writeBytes("data")
        output.writeInt(Integer.reverseBytes(dataLength))
        output.setLength(44 + samplesWritten * 2L)
        output.close()
        closed = true
        check(partial.renameTo(target)) { "无法保存录音。" }
        return target
    }

    override fun close() {
        try {
            if (!closed) output.close()
        } finally {
            partial.delete()
        }
    }

    private fun recordingName(): String {
        val date = SimpleDateFormat("yyyy-MM-dd_HH-mm-ss", Locale.ROOT).format(Date())
        return "${date}_${UUID.randomUUID()}.wav"
    }
}
