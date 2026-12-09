package com.redcloudtiming.instrumentpractice

import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Handler
import android.os.Looper
import java.io.File

class RecordingCaptureService : PracticeAudioService() {
    internal data class Request(
        val minFrequency: Double,
        val maxFrequency: Double,
        val windowSize: Int,
        val overlapRatio: Double,
        val onReading: (Map<String, Any>) -> Unit,
        val onStarted: (Exception?) -> Unit,
        val onInterrupted: (String?) -> Unit
    )

    companion object {
        internal var active: RecordingCaptureService? = null
            private set
        private var pending: Request? = null

        internal fun start(context: Context, request: Request) {
            check(pending == null && active?.tracker == null) { "已有录音正在进行。" }
            pending = request
            try {
                context.startPracticeAudio(RecordingCaptureService::class.java)
            } catch (error: RuntimeException) {
                pending = null
                throw error
            }
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private var tracker: PitchTracker? = null
    private var request: Request? = null

    private fun showRecording(paused: Boolean) {
        showStatus(101, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE, "听音录音",
            if (paused) "录音已暂停，点按返回应用" else "录音进行中，点按返回应用",
            android.R.drawable.ic_btn_speak_now)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val next = pending.also { pending = null }
        if (next == null) {
            if (tracker == null) stopSelf(startId)
            return START_NOT_STICKY
        }
        active = this
        try {
            showRecording(false)
            keepProcessorAwake(true)
            request = next
            tracker = PitchTracker(
                { reading -> main.post { if (request === next) next.onReading(reading) } },
                File(filesDir, "recordings"),
                {
                    main.post {
                        if (request === next) next.onInterrupted(runCatching { finish() }.getOrNull())
                    }
                }
            ).apply {
                setFrequencyRange(next.minFrequency, next.maxFrequency)
                setWindowSize(next.windowSize)
                setOverlapRatio(next.overlapRatio)
            }
            tracker!!.start()
            next.onStarted(null)
        } catch (error: Exception) {
            runCatching { finish() }
            next.onStarted(error)
        }
        return START_NOT_STICKY
    }

    internal fun pause() {
        tracker?.pause()
        keepProcessorAwake(false)
        showRecording(true)
    }

    internal fun resume() {
        keepProcessorAwake(true)
        try {
            tracker?.resume()
            showRecording(false)
        } catch (error: Exception) {
            keepProcessorAwake(false)
            throw error
        }
    }

    internal fun finish(): String? {
        val capture = tracker
        tracker = null
        try {
            return capture?.stop()
        } finally {
            request = null
            keepProcessorAwake(false)
            stopSelf()
        }
    }

    override fun onDestroy() {
        if (active === this) active = null
        runCatching { tracker?.stop() }
        request = null
        tracker = null
        super.onDestroy()
    }
}
