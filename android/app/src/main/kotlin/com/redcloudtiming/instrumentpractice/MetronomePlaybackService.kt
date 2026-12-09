package com.redcloudtiming.instrumentpractice

import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import kotlin.math.roundToLong

class MetronomePlaybackService : PracticeAudioService() {
    internal data class Pattern(
        val bpm: Int,
        val roles: List<List<String>>,
        val style: String,
        val vibrate: Boolean
    )

    companion object {
        internal var onTick: ((Map<String, Any>) -> Unit)? = null
        internal var onFailure: ((String) -> Unit)? = null
        private var active: MetronomePlaybackService? = null
        private var pending: Pattern? = null

        internal fun start(context: Context, pattern: Pattern) {
            pending = pattern
            try {
                context.startPracticeAudio(MetronomePlaybackService::class.java)
            } catch (error: RuntimeException) {
                pending = null
                throw error
            }
        }

        internal fun update(pattern: Pattern) {
            if (pending != null) pending = pattern else active?.updatePattern(pattern)
        }

        internal fun snapshot(): Map<String, Any>? = active?.lastTick

        internal fun stop() {
            pending = null
            active?.finish()
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private val tone by lazy { MetronomeTone(this) }
    private lateinit var thread: HandlerThread
    private lateinit var clock: Handler
    private var pattern: Pattern? = null
    private var beat = 0
    private var subdivision = -1
    private var nextAt = 0.0
    @Volatile private var lastTick: Map<String, Any>? = null
    @Volatile private var playing = false

    override fun onCreate() {
        super.onCreate()
        thread = HandlerThread("FluteMetronome").apply { start() }
        clock = Handler(thread.looper)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val next = pending.also { pending = null }
        try {
            showStatus(102, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
                "节拍器", "节拍器运行中，点按返回应用", android.R.drawable.ic_media_play)
            if (next == null) {
                if (!playing) stopSelf(startId)
                return START_NOT_STICKY
            }
            active = this
            keepProcessorAwake(true)
            playing = true
            clock.removeCallbacksAndMessages(null)
            clock.post {
                pattern = next
                beat = 0
                subdivision = -1
                nextAt = SystemClock.uptimeMillis().toDouble()
                tick.run()
            }
        } catch (_: RuntimeException) {
            finish()
            onFailure?.invoke("无法启动后台节拍器。")
        }
        return START_NOT_STICKY
    }

    private val tick = Runnable {
        val config = pattern ?: return@Runnable
        if (!playing) return@Runnable
        if (subdivision + 1 < config.roles[beat].size) {
            subdivision++
        } else {
            beat = (beat + 1) % config.roles.size
            subdivision = 0
        }
        val role = config.roles[beat][subdivision]
        try {
            tone.play(role, config.style, config.vibrate && role != "rest")
        } catch (_: RuntimeException) {
            main.post {
                if (playing) {
                    finish()
                    onFailure?.invoke("节拍声音播放失败。")
                }
            }
            return@Runnable
        }
        val state = mapOf("beat" to beat + 1, "subdivision" to subdivision, "pulse" to (role == "downbeat"))
        lastTick = state
        main.post { if (playing) onTick?.invoke(state) }
        scheduleAfter(config, nextAt)
    }

    private fun scheduleAfter(config: Pattern, base: Double) {
        val delay = 60000.0 / config.bpm / config.roles[beat].size
        val now = SystemClock.uptimeMillis().toDouble()
        nextAt = base + delay
        if (nextAt <= now) nextAt = now + delay
        clock.postAtTime(tick, nextAt.roundToLong())
    }

    private fun updatePattern(next: Pattern) {
        clock.post {
            val previous = pattern ?: return@post
            val oldBeat = beat
            beat = beat.coerceAtMost(next.roles.lastIndex)
            subdivision = subdivision.coerceAtMost(next.roles[beat].lastIndex)
            pattern = next
            if (previous.bpm != next.bpm || oldBeat != beat ||
                previous.roles[oldBeat].size != next.roles[beat].size) {
                clock.removeCallbacks(tick)
                scheduleAfter(next, SystemClock.uptimeMillis().toDouble())
            }
        }
    }

    private fun finish() {
        playing = false
        lastTick = null
        clock.removeCallbacksAndMessages(null)
        clock.post { tone.release() }
        keepProcessorAwake(false)
        if (active === this) active = null
        stopSelf()
    }

    override fun onDestroy() {
        playing = false
        if (active === this) active = null
        clock.removeCallbacksAndMessages(null)
        clock.post { tone.release() }
        thread.quitSafely()
        super.onDestroy()
    }
}
