package com.redcloudtiming.instrumentpractice

import android.content.Context
import android.media.AudioAttributes
import android.media.SoundPool
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.FlutterInjector
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** A small sample player. Sound-bank selection, tuning and filenames live in Dart/data. */
class ReferencePianoPlayer(private val context: Context) : MethodChannel.MethodCallHandler {
    private data class PlayingStream(val id: Int, val gain: Float)
    private data class FadingStream(val gain: Float, val startedAt: Long)

    private companion object {
        const val MAX_STREAMS = 32
        const val HELD_PRIORITY = 1
        const val FADING_PRIORITY = 0
        const val RELEASE_MS = 25L
        const val VOLUME_STEP_MS = 5L
    }

    private var pool: SoundPool? = null
    private val sounds = mutableMapOf<String, Int>()
    private val remaining = mutableSetOf<Int>()
    private val streamsByNote = mutableMapOf<Int, PlayingStream>()
    private val fadingStreams = mutableMapOf<Int, FadingStream>()
    private val handler = Handler(Looper.getMainLooper())
    private val fadeTick = Runnable(::advanceFades)
    private var pending: MethodChannel.Result? = null
    private var loadTimeout: Runnable? = null
    private var foreground = true

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "load" -> load(call.argument<List<String>>("samples") ?: emptyList(), result)
                "changeNotes" -> {
                    if (foreground) changeNotes(call)
                    result.success(null)
                }
                "stopAll" -> { stopAll(); result.success(null) }
                "release" -> { release(); result.success(null) }
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            if (pending === result) {
                failLoad(error.message ?: "钢琴音源加载失败。")
            } else {
                result.error("REFERENCE_PIANO_ERROR", error.message, null)
            }
        }
    }

    private fun changeNotes(call: MethodCall) {
        val released = call.argument<List<Int>>("released").orEmpty()
        val pressed = call.argument<List<Map<String, Any>>>("pressed").orEmpty()
        val now = SystemClock.uptimeMillis()
        released.forEach { fadeNote(it, now) }
        if (pressed.isEmpty()) return

        check(pending == null) { "钢琴音源尚未加载完成。" }
        val player = checkNotNull(pool) { "钢琴音源尚未加载完成。" }
        val gain = (call.argument<Number>("gain") ?: 1.0).toFloat()
        require(gain in 0f..1f) { "钢琴音量超出范围。" }
        for (note in pressed) {
            val midi = (note["midi"] as? Int) ?: -1
            val rate = (note["rate"] as? Number)?.toDouble() ?: 1.0
            require(midi in 21..108 && rate in 0.5..2.0) { "钢琴音高超出范围。" }
            val sound = sounds[note["asset"] as? String] ?: error("未找到钢琴采样。")
            fadeNote(midi, now)
            val stream = player.play(sound, gain, gain, HELD_PRIORITY, 0, rate.toFloat())
            check(stream != 0) { "钢琴暂时无法播放。" }
            streamsByNote[midi] = PlayingStream(stream, gain)
        }
    }

    private fun load(assets: List<String>, result: MethodChannel.Result) {
        require(assets.isNotEmpty() && assets.size <= 88 && assets.distinct().size == assets.size)
        release()
        val next = SoundPool.Builder().setMaxStreams(MAX_STREAMS)
            .setAudioAttributes(AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
            .build()
        pool = next
        pending = result
        next.setOnLoadCompleteListener { source, soundId, status ->
            if (pool !== source || pending == null) return@setOnLoadCompleteListener
            if (status != 0) {
                failLoad("钢琴采样解码失败。")
            } else {
                remaining.remove(soundId)
                if (remaining.isEmpty()) {
                    loadTimeout?.let(handler::removeCallbacks)
                    loadTimeout = null
                    val completed = pending
                    pending = null
                    completed?.success(null)
                }
            }
        }
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            for (asset in assets) {
                require(asset.startsWith("assets/audio/reference_piano/") && !asset.contains(".."))
                // Copying also supports compressed APK assets and future WAV/FLAC banks.
                val file = java.io.File.createTempFile("piano-", ".sample", context.cacheDir)
                try {
                    context.assets.open(loader.getLookupKeyForAsset(asset)).use { input ->
                        file.outputStream().use { output -> input.copyTo(output) }
                    }
                    val id = next.load(file.absolutePath, 1)
                    check(id != 0) { "钢琴采样加载失败。" }
                    sounds[asset] = id
                    remaining.add(id)
                } finally {
                    file.delete()
                }
            }
            loadTimeout = Runnable { failLoad("钢琴音源加载超时。") }.also {
                handler.postDelayed(it, 15000)
            }
        } catch (error: Exception) {
            failLoad(error.message ?: "钢琴音源加载失败。")
        }
    }

    private fun failLoad(message: String) {
        val failed = pending
        pending = null
        release()
        failed?.error("REFERENCE_PIANO_LOAD_ERROR", message, null)
    }

    private fun fadeNote(midi: Int, now: Long) {
        val stream = streamsByNote.remove(midi) ?: return
        // Prefer reclaiming a fading tail to interrupting a key still held down.
        pool?.setPriority(stream.id, FADING_PRIORITY)
        if (fadingStreams.isEmpty()) handler.postAtTime(fadeTick, now + VOLUME_STEP_MS)
        // A re-press of the same MIDI note has a different stream ID.
        fadingStreams[stream.id] = FadingStream(stream.gain, now)
    }

    private fun advanceFades() {
        val player = pool ?: return
        val now = SystemClock.uptimeMillis()
        val fades = fadingStreams.iterator()
        while (fades.hasNext()) {
            val (id, fade) = fades.next()
            val remaining = 1f - (now - fade.startedAt).toFloat() / RELEASE_MS
            if (remaining <= 0f) {
                player.stop(id)
                fades.remove()
            } else {
                val gain = fade.gain * remaining * remaining
                player.setVolume(id, gain, gain)
            }
        }
        if (fadingStreams.isNotEmpty()) handler.postDelayed(fadeTick, VOLUME_STEP_MS)
    }

    fun stopAll() {
        handler.removeCallbacks(fadeTick)
        streamsByNote.values.forEach { pool?.stop(it.id) }
        fadingStreams.keys.forEach { pool?.stop(it) }
        streamsByNote.clear()
        fadingStreams.clear()
    }

    fun setForeground(value: Boolean) {
        foreground = value
        if (!value) stopAll()
    }

    fun release() {
        loadTimeout?.let(handler::removeCallbacks)
        loadTimeout = null
        val cancelled = pending
        pending = null
        cancelled?.error("REFERENCE_PIANO_CANCELLED", "钢琴加载已取消。", null)
        stopAll()
        pool?.release()
        pool = null
        sounds.clear()
        remaining.clear()
    }
}
