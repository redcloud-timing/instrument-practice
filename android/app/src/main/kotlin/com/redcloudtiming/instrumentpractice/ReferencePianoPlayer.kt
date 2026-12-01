package com.redcloudtiming.instrumentpractice

import android.content.Context
import android.media.AudioAttributes
import android.media.SoundPool
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** A small sample player. Sound-bank selection, tuning and filenames live in Dart/data. */
class ReferencePianoPlayer(private val context: Context) : MethodChannel.MethodCallHandler {
    private var pool: SoundPool? = null
    private val sounds = mutableMapOf<String, Int>()
    private val remaining = mutableSetOf<Int>()
    private val streamsByNote = mutableMapOf<Int, Int>()
    private val handler = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var loadTimeout: Runnable? = null
    private var foreground = true

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "load" -> load(call.argument<List<String>>("samples") ?: emptyList(), result)
                "noteOn" -> {
                    if (!foreground) { result.success(null); return }
                    check(pending == null) { "钢琴音源尚未加载完成。" }
                    val midi = call.argument<Int>("midi") ?: -1
                    require(midi in 21..108) { "钢琴音高超出范围。" }
                    val asset = call.argument<String>("asset") ?: ""
                    val rate = call.argument<Double>("rate") ?: 1.0
                    require(rate.isFinite() && rate in 0.5..2.0) { "钢琴音高超出范围。" }
                    val sound = sounds[asset] ?: error("未找到钢琴采样。")
                    stopNote(midi)
                    val stream = pool?.play(sound, 1f, 1f, 0, 0, rate.toFloat()) ?: 0
                    check(stream != 0) { "钢琴暂时无法播放。" }
                    // Adjacent notes may share a sample but each owns its own stream.
                    streamsByNote[midi] = stream
                    result.success(null)
                }
                "noteOff" -> {
                    call.argument<Int>("midi")?.let(::stopNote)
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

    private fun load(assets: List<String>, result: MethodChannel.Result) {
        require(assets.isNotEmpty() && assets.size <= 88 && assets.distinct().size == assets.size)
        release()
        val next = SoundPool.Builder().setMaxStreams(10)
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

    private fun stopNote(midi: Int) {
        streamsByNote.remove(midi)?.let { pool?.stop(it) }
    }

    fun stopAll() {
        streamsByNote.values.forEach { pool?.stop(it) }
        streamsByNote.clear()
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
