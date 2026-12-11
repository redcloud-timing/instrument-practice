package com.redcloudtiming.instrumentpractice

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

abstract class PracticeAudioService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    final override fun onBind(intent: Intent?): IBinder? = null

    protected fun showStatus(
        id: Int, type: Int, title: String, status: String, icon: Int, action: Notification.Action? = null
    ) {
        val channelId = "practice_audio"
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(channelId, "练习音频", NotificationManager.IMPORTANCE_LOW)
            )
            Notification.Builder(this, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val openApp = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            ), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        if (action != null) builder.addAction(action)
        val notification = builder.setSmallIcon(icon)
            .setContentTitle(title).setContentText(status).setContentIntent(openApp)
            .setOngoing(true).setOnlyAlertOnce(true).setShowWhen(false).build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(id, notification, type)
        } else {
            startForeground(id, notification)
        }
    }

    protected fun keepProcessorAwake(awake: Boolean) {
        if (awake && wakeLock == null) {
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "${packageName}:${javaClass.simpleName}")
                .apply { acquire() }
        } else if (!awake) {
            wakeLock?.release()
            wakeLock = null
        }
    }

    override fun onDestroy() {
        keepProcessorAwake(false)
        super.onDestroy()
    }
}

internal fun Context.startPracticeAudio(service: Class<out PracticeAudioService>) {
    val intent = Intent(this, service)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        startForegroundService(intent)
    } else {
        startService(intent)
    }
}
