package com.redcloudtiming.instrumentpractice

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.SystemClock
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt

internal object RecordingAudioImport {
    fun import(context: Context, uri: Uri, directory: File): File {
        val source = MediaExtractor()
        try {
            source.setDataSource(context, uri, null)
            val index = (0 until source.trackCount).firstOrNull {
                source.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: error("文件没有音轨。")
            val format = source.getTrackFormat(index)
            val mime = checkNotNull(format.getString(MediaFormat.KEY_MIME))
            source.selectTrack(index)
            return RecordingWavWriter(directory).use { wav ->
                val pcm = PcmConverter(wav)
                if (mime == "audio/raw") {
                    val buffer = ByteBuffer.allocate(256 * 1024)
                    while (true) {
                        buffer.clear()
                        val count = source.readSampleData(buffer, 0)
                        if (count < 0) break
                        buffer.position(0)
                        buffer.limit(count)
                        appendPcm(pcm, buffer, format)
                        source.advance()
                    }
                } else {
                    decode(source, format, mime, pcm)
                }
                pcm.finish()
                checkNotNull(wav.finish()) { "音频文件为空。" }
            }
        } finally {
            source.release()
        }
    }

    private fun decode(source: MediaExtractor, format: MediaFormat, mime: String, pcm: PcmConverter) {
        val codec = MediaCodec.createDecoderByType(mime)
        try {
            codec.configure(format, null, null, 0)
            codec.start()
            val info = MediaCodec.BufferInfo()
            var inputEnded = false
            var lastOutput = SystemClock.elapsedRealtime()
            while (true) {
                if (!inputEnded) {
                    val index = codec.dequeueInputBuffer(10_000)
                    if (index >= 0) {
                        val buffer = checkNotNull(codec.getInputBuffer(index))
                        buffer.clear()
                        val count = source.readSampleData(buffer, 0)
                        if (count < 0) {
                            codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputEnded = true
                        } else {
                            codec.queueInputBuffer(index, 0, count, source.sampleTime, 0)
                            source.advance()
                        }
                    }
                }
                val index = codec.dequeueOutputBuffer(info, 10_000)
                if (index >= 0) {
                    try {
                        if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                            val buffer = checkNotNull(codec.getOutputBuffer(index))
                            buffer.limit(info.offset + info.size)
                            buffer.position(info.offset)
                            appendPcm(pcm, buffer, codec.getOutputFormat(index))
                        }
                    } finally {
                        codec.releaseOutputBuffer(index, false)
                    }
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                    lastOutput = SystemClock.elapsedRealtime()
                }
                check(SystemClock.elapsedRealtime() - lastOutput < 15_000) { "音频解码超时。" }
            }
        } finally {
            codec.release()
        }
    }

    private fun appendPcm(pcm: PcmConverter, buffer: ByteBuffer, format: MediaFormat) {
        val encoding = if (format.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
            format.getInteger(MediaFormat.KEY_PCM_ENCODING)
        } else AudioFormat.ENCODING_PCM_16BIT
        pcm.append(buffer, format.getInteger(MediaFormat.KEY_SAMPLE_RATE),
            format.getInteger(MediaFormat.KEY_CHANNEL_COUNT), encoding)
    }

    internal class PcmConverter(private val wav: RecordingWavWriter) {
        private val targetRate = RecordingWavWriter.sampleRate
        private val output = ShortArray(4096)
        private var buffered = 0
        private var inputRate = 0
        private var outputChannels = 1
        private var sampleIndex = -1L
        private var nextOutput = 0L
        private var previousLeft = 0.0
        private var previousRight = 0.0

        fun append(buffer: ByteBuffer, rate: Int, channels: Int, encoding: Int) {
            require(rate > 0 && channels > 0)
            check(inputRate == 0 || inputRate == rate) { "音频中途改变了采样率。" }
            if (inputRate == 0) {
                outputChannels = if (channels == 2) 2 else 1
                wav.setChannels(outputChannels)
            }
            inputRate = rate
            val bytesPerSample = when (encoding) {
                AudioFormat.ENCODING_PCM_8BIT -> 1
                AudioFormat.ENCODING_PCM_16BIT -> 2
                AudioFormat.ENCODING_PCM_24BIT_PACKED -> 3
                AudioFormat.ENCODING_PCM_FLOAT, AudioFormat.ENCODING_PCM_32BIT -> 4
                else -> error("不支持此 PCM 格式。")
            }
            buffer.order(ByteOrder.LITTLE_ENDIAN)
            val bytesPerFrame = bytesPerSample * channels
            check(buffer.remaining() % bytesPerFrame == 0) { "音频样本不完整。" }
            while (buffer.hasRemaining()) {
                var sum = 0.0
                var left = 0.0
                repeat(channels) { channel ->
                    val sample = when (encoding) {
                        AudioFormat.ENCODING_PCM_8BIT -> ((buffer.get().toInt() and 255) - 128) * 256.0
                        AudioFormat.ENCODING_PCM_16BIT -> buffer.short.toDouble()
                        AudioFormat.ENCODING_PCM_24BIT_PACKED -> {
                            val low = buffer.get().toInt() and 255
                            val middle = buffer.get().toInt() and 255
                            ((buffer.get().toInt() shl 16) or (middle shl 8) or low) / 256.0
                        }
                        AudioFormat.ENCODING_PCM_32BIT -> buffer.int / 65536.0
                        else -> buffer.float.toDouble().let { if (it.isFinite()) it * 32768 else 0.0 }
                    }
                    if (channel == 0) left = sample
                    sum += sample
                }
                if (outputChannels == 2 && channels == 2) {
                    addFrame(left, sum - left)
                } else {
                    val mono = sum / channels
                    addFrame(mono, mono)
                }
            }
        }

        // Keep the fractional position across decoder buffers so conversion never loses time at a boundary.
        private fun addFrame(left: Double, right: Double) {
            sampleIndex++
            if (sampleIndex == 0L) {
                previousLeft = left
                previousRight = right
            }
            val position = sampleIndex * targetRate
            while (nextOutput <= position) {
                val mix = 1.0 - (position - nextOutput).toDouble() / targetRate
                emit(previousLeft + (left - previousLeft) * mix)
                if (outputChannels == 2) emit(previousRight + (right - previousRight) * mix)
                nextOutput += inputRate
            }
            previousLeft = left
            previousRight = right
        }

        private fun emit(sample: Double) {
            output[buffered++] = sample.coerceIn(-32768.0, 32767.0).roundToInt().toShort()
            if (buffered == output.size) {
                wav.write(output, buffered)
                buffered = 0
            }
        }

        fun finish() {
            while (nextOutput < (sampleIndex + 1) * targetRate) {
                emit(previousLeft)
                if (outputChannels == 2) emit(previousRight)
                nextOutput += inputRate
            }
            if (buffered > 0) wav.write(output, buffered)
        }
    }
}
