package com.inaivo.app

import android.app.NotificationChannel
import android.content.ActivityNotFoundException
import android.content.Intent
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
import java.io.File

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

    /** Opens WhatsApp (or WhatsApp Business) on one customer's chat with the PDF attached. The person presses Send there. */
    private fun whatsapp(bytes: ByteArray, name: String, phone: String, message: String): Boolean {
        val dir = File(cacheDir, "share").apply { mkdirs() }
        dir.listFiles()?.forEach { if (System.currentTimeMillis() - it.lastModified() > 86_400_000) it.delete() }
        val file = File(dir, name.replace(Regex("[^A-Za-z0-9._-]"), "-"))
        file.writeBytes(bytes)
        val uri = Uri.Builder().scheme("content").authority("$packageName.share").appendPath(file.name).build()
        for (app in listOf("com.whatsapp", "com.whatsapp.w4b")) {
            val send = Intent(Intent.ACTION_SEND).setType("application/pdf").setPackage(app)
                .putExtra(Intent.EXTRA_STREAM, uri).putExtra(Intent.EXTRA_TEXT, message)
                .putExtra("jid", "$phone@s.whatsapp.net")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            try { startActivity(send); return true } catch (_: ActivityNotFoundException) { }
        }
        return false
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "inaivo/share").setMethodCallHandler { call, result ->
            if (call.method != "whatsapp") return@setMethodCallHandler result.notImplemented()
            val bytes = call.argument<ByteArray>("bytes")
            val name = call.argument<String>("name")
            val phone = call.argument<String>("phone")
            if (bytes == null || name == null || phone == null) return@setMethodCallHandler result.error("args", "missing", null)
            if (whatsapp(bytes, name, phone, call.argument<String>("message") ?: "")) result.success(null)
            else result.error("none", "WhatsApp is not installed", null)
        }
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
