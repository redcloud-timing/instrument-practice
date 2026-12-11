package com.redcloudtiming.instrumentpractice

import android.app.Notification
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import kotlin.math.roundToLong

class MetronomePlaybackService : PracticeAudioService() {
    companion object {
        private const val ACTION_STOP = "com.redcloudtiming.instrumentpractice.STOP_METRONOME"
        private const val EXTRA_SESSION = "metronomeSession"
        private const val NOTIFICATION_ID = 102

        internal var onTick: ((Map<String, Any?>) -> Unit)? = null
        internal var onEnded: ((Map<String, Any?>) -> Unit)? = null
        private var active: MetronomePlaybackService? = null
        private var pending: MetronomeClock.Pattern? = null

        internal fun start(context: Context, pattern: MetronomeClock.Pattern) {
            pending = pattern
            try {
                context.startPracticeAudio(MetronomePlaybackService::class.java)
            } catch (error: RuntimeException) {
                pending = null
                throw error
            }
        }

        internal fun update(pattern: MetronomeClock.Pattern) {
            if (pending?.session == pattern.session) {
                pending = pattern
            } else {
                active?.updatePattern(pattern)
            }
        }

        internal fun snapshot(): Map<String, Any?>? = active?.snapshotForSession()

        internal fun stop(session: Int? = null) {
            if (session == null || pending?.session == session) pending = null
            active?.let {
                if (session == null || it.session == session) it.finish()
            }
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private val tone by lazy { MetronomeTone(this) }
    private lateinit var thread: HandlerThread
    private lateinit var clock: Handler
    private var metronome: MetronomeClock? = null
    @Volatile private var session: Int? = null
    @Volatile private var lastTick: Map<String, Any?>? = null

    override fun onCreate() {
        super.onCreate()
        thread = HandlerThread("FluteMetronome").apply { start() }
        clock = Handler(thread.looper)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            if (session == intent.getIntExtra(EXTRA_SESSION, -1)) finish()
            else if (session == null && pending == null) stopSelf(startId)
            return START_NOT_STICKY
        }

        val next = pending.also { pending = null }
        if (next == null && session != null) return START_NOT_STICKY
        session = next?.session
        lastTick = null
        try {
            showStatus(
                NOTIFICATION_ID, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
                "节拍器", "节拍器运行中", android.R.drawable.ic_media_play,
                next?.let { stopAction(it.session) }
            )
            if (next == null) {
                stopSelf(startId)
                return START_NOT_STICKY
            }
            active = this
            keepProcessorAwake(true)
            clock.removeCallbacksAndMessages(null)
            clock.post {
                metronome = MetronomeClock(next, SystemClock.uptimeMillis())
                tick.run()
            }
        } catch (_: RuntimeException) {
            finish("无法启动后台节拍器。")
        }
        return START_NOT_STICKY
    }

    private fun stopAction(session: Int): Notification.Action {
        val intent = Intent(this, MetronomePlaybackService::class.java)
            .setAction(ACTION_STOP)
            .putExtra(EXTRA_SESSION, session)
        val stop = PendingIntent.getService(
            this, session, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        return Notification.Action.Builder(
            Icon.createWithResource(this, android.R.drawable.ic_menu_close_clear_cancel),
            "停止", stop
        ).build()
    }

    private val tick = object : Runnable {
        override fun run() {
            val playback = metronome ?: return
            val config = playback.pattern
            if (session != config.session) return
            val next = playback.advance(SystemClock.uptimeMillis())
            try {
                tone.play(next.role, config.style, config.vibrate && next.role != "rest")
            } catch (_: RuntimeException) {
                main.post {
                    if (session == config.session) finish("节拍声音播放失败。")
                }
                return
            }
            val state = mapOf(
                "session" to config.session, "beat" to next.beat, "subdivision" to next.subdivision,
                "bpm" to next.bpm, "rampId" to next.rampId, "pulse" to (next.role == "downbeat")
            )
            lastTick = state
            main.post { if (session == config.session) onTick?.invoke(state) }
            if (session == config.session) clock.postAtTime(this, playback.nextAt.roundToLong())
        }
    }

    private fun updatePattern(next: MetronomeClock.Pattern) {
        clock.post {
            val playback = metronome ?: return@post
            if (session == next.session && playback.pattern.session == next.session) {
                playback.pattern = next
            }
        }
    }

    private fun snapshotForSession(): Map<String, Any?>? =
        lastTick?.takeIf { it["session"] == session }

    private fun endSession(error: String? = null) {
        val previous = session ?: return
        val state = snapshotForSession()
        session = null
        lastTick = null
        if (active === this) active = null
        onEnded?.invoke(mapOf(
            "session" to previous, "bpm" to state?.get("bpm"),
            "rampId" to state?.get("rampId"), "error" to error
        ))
    }

    private fun finish(error: String? = null) {
        endSession(error)
        clock.removeCallbacksAndMessages(null)
        clock.post { tone.release() }
        keepProcessorAwake(false)
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        endSession()
        clock.removeCallbacksAndMessages(null)
        clock.post { tone.release() }
        thread.quitSafely()
        super.onDestroy()
    }
}
