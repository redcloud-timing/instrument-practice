package com.redcloudtiming.instrumentpractice

import android.content.Context
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

internal class MetronomeTone(private val context: Context) {
    private var toneGenerator: ToneGenerator? = null

    fun release() {
        toneGenerator?.release()
        toneGenerator = null
    }

    fun play(
        role: String,
        soundStyle: String,
        vibrate: Boolean
    ) {
        if (vibrate) {
            vibrateTick(role)
        }

        if (role == "rest" || soundStyle == "silent") {
            return
        }

        val generator = toneGenerator ?: ToneGenerator(
            AudioManager.STREAM_MUSIC,
            100
        ).also { toneGenerator = it }

        generator.startTone(toneTypeFor(role, soundStyle), durationFor(role))
    }

    private fun toneTypeFor(role: String, soundStyle: String): Int {
        return when (soundStyle) {
            "wood" -> when (role) {
                "downbeat" -> ToneGenerator.TONE_DTMF_1
                "subdivision" -> ToneGenerator.TONE_DTMF_3
                else -> ToneGenerator.TONE_DTMF_2
            }
            "electronic" -> when (role) {
                "downbeat" -> ToneGenerator.TONE_DTMF_9
                "subdivision" -> ToneGenerator.TONE_DTMF_6
                else -> ToneGenerator.TONE_DTMF_8
            }
            "soft" -> when (role) {
                "downbeat" -> ToneGenerator.TONE_PROP_PROMPT
                "subdivision" -> ToneGenerator.TONE_PROP_ACK
                else -> ToneGenerator.TONE_PROP_BEEP
            }
            "digital" -> when (role) {
                "downbeat" -> ToneGenerator.TONE_DTMF_D
                "subdivision" -> ToneGenerator.TONE_DTMF_S
                else -> ToneGenerator.TONE_DTMF_P
            }
            "warm" -> when (role) {
                "downbeat" -> ToneGenerator.TONE_DTMF_5
                "subdivision" -> ToneGenerator.TONE_DTMF_6
                else -> ToneGenerator.TONE_DTMF_4
            }
            "bright" -> when (role) {
                "downbeat" -> ToneGenerator.TONE_DTMF_7
                "subdivision" -> ToneGenerator.TONE_DTMF_9
                else -> ToneGenerator.TONE_DTMF_8
            }
            "deep" -> when (role) {
                "downbeat" -> ToneGenerator.TONE_DTMF_0
                "subdivision" -> ToneGenerator.TONE_DTMF_A
                else -> ToneGenerator.TONE_DTMF_1
            }
            else -> when (role) {
                "downbeat" -> ToneGenerator.TONE_PROP_BEEP2
                "subdivision" -> ToneGenerator.TONE_PROP_ACK
                else -> ToneGenerator.TONE_PROP_BEEP
            }
        }
    }

    private fun durationFor(role: String): Int {
        return when (role) {
            "downbeat" -> 90
            "subdivision" -> 35
            else -> 60
        }
    }

    @Suppress("DEPRECATION")
    private fun vibrateTick(role: String) {
        if (role == "rest") return

        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = context.getSystemService(VibratorManager::class.java)
            manager.defaultVibrator
        } else {
            context.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        }

        if (!vibrator.hasVibrator()) return

        val durationMs = if (role == "downbeat") 24L else 10L
        val amplitude = if (role == "downbeat") 180 else 80

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator.vibrate(
                VibrationEffect.createOneShot(durationMs, amplitude)
            )
        } else {
            vibrator.vibrate(durationMs)
        }
    }

}
