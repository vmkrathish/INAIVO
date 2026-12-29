package com.inaivo.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.VibrationEffect
import android.os.Vibrator
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Notifications that arrive while the app is closed ring with the INAIVO chime. Android fixes a channel's sound when it is first created.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel("inaivo_alerts", "Alerts", NotificationManager.IMPORTANCE_HIGH)
            channel.setSound(
                Uri.parse("android.resource://$packageName/${R.raw.inaivo_chime}"),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build(),
            )
            channel.enableVibration(true)
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    /** A short double vibration for an alert that arrives while the app is open. Android handles the closed-app case through the channel. */
    private fun buzz() {
        @Suppress("DEPRECATION")
        val vibrator = getSystemService(VIBRATOR_SERVICE) as Vibrator
        val pattern = longArrayOf(0, 180, 120, 180)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1))
        else @Suppress("DEPRECATION") vibrator.vibrate(pattern, -1)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "inaivo/notify").setMethodCallHandler { call, result ->
            if (call.method != "chime") return@setMethodCallHandler result.notImplemented()
            MediaPlayer.create(this, R.raw.inaivo_chime, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build(), 0)?.apply {
                setOnCompletionListener { it.release() }
                start()
            }
            buzz()
            result.success(null)
        }
    }
}
