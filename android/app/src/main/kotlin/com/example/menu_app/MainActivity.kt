package com.example.menu_app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaPlayer
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val alertAction = "com.example.menu_app.OPEN_ALERT"
    private var ordersChannel: MethodChannel? = null
    private val notificationManager get() = getSystemService(NotificationManager::class.java)
    private val alertTypes = listOf(
        "new_order", "order_ready_for_pickup", "order_unready", "waiter_called",
        "bill_requested", "payment_confirmed", "kitchen_help", "product_unavailable",
        "kitchen_help_acknowledged", "product_stockout_acknowledged", "bill_reopened",
        "staff_incident"
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ordersChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "menuapp/orders")
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "menuapp/kitchen-display")
            .setMethodCallHandler { call, result ->
                if (call.method == "setAwake") {
                    if (call.arguments == true) window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    result.success(null)
                } else result.notImplemented()
            }
        ordersChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "takeOpenedAlert" -> {
                    val target = intent.takeIf { it.action == alertAction }?.data
                    if (target != null) setIntent(Intent(this, MainActivity::class.java))
                    result.success(target?.let { mapOf("type" to it.host, "id" to it.lastPathSegment) })
                }
                "prepare" -> {
                    if (Build.VERSION.SDK_INT >= 26) {
                        alertTypes.forEach { type ->
                            createChannel("${type}_v3", alertTitle(type))
                        }
                        for (sound in 0..1) for (vibration in 0..1) {
                            createPushChannel(sound == 1, vibration == 1)
                        }
                    }
                    val preferences = getPreferences(MODE_PRIVATE)
                    if (Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
                        !preferences.getBoolean("requested_order_notifications", false)) {
                        preferences.edit().putBoolean("requested_order_notifications", true).apply()
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 102)
                    }
                    result.success(null)
                }
                "show" -> {
                    val type = call.argument<String>("type")
                    val id = call.argument<Any>("id")?.toString()
                    val table = call.argument<String>("table")
                    val body = call.argument<String>("body")
                    if (type != null && id != null && table != null) showAlert(type, id, table, body)
                    result.success(null)
                }
                "playSound" -> {
                    val type = call.argument<String>("type")
                    if (type != null) playStaffAlertSound(type)
                    result.success(null)
                }
                "vibrate" -> {
                    val type = call.argument<String>("type")
                    if (type != null) vibrateStaffAlert(type)
                    result.success(null)
                }
                "clear" -> {
                    notificationManager.cancelAll()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == alertAction) ordersChannel?.invokeMethod("alertOpened", null)
    }

    private fun createChannel(id: String, name: String) {
        val channel = NotificationChannel(id, name, NotificationManager.IMPORTANCE_HIGH)
        channel.setSound(null, null)
        channel.enableVibration(false)
        notificationManager.createNotificationChannel(channel)
    }

    private fun createPushChannel(soundEnabled: Boolean, vibrationEnabled: Boolean) {
        val id = "menuapp_v4_${if (soundEnabled) 1 else 0}_${if (vibrationEnabled) 1 else 0}"
        val channelName = when {
            soundEnabled && vibrationEnabled -> "Avisos con sonido y vibración"
            soundEnabled -> "Avisos con sonido"
            vibrationEnabled -> "Avisos con vibración"
            else -> "Avisos silenciosos"
        }
        val channel = NotificationChannel(id, channelName, NotificationManager.IMPORTANCE_HIGH)
        if (soundEnabled) {
            val soundName = "new_order"
            val soundId = resources.getIdentifier(soundName, "raw", packageName)
            if (soundId != 0) {
                channel.setSound(
                    Uri.parse("android.resource://$packageName/raw/$soundName"),
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                        .build(),
                )
            }
        } else {
            channel.setSound(null, null)
        }
        channel.enableVibration(vibrationEnabled)
        if (vibrationEnabled) {
            channel.vibrationPattern = longArrayOf(0, 160, 80, 220)
        }
        notificationManager.createNotificationChannel(channel)
    }

    private fun playStaffAlertSound(type: String) {
        if (type !in alertTypes) return
        val resource = resources.getIdentifier(alertSoundResource(type), "raw", packageName)
        if (resource == 0) return
        MediaPlayer.create(this, resource)?.let { player ->
            player.setOnCompletionListener { it.release() }
            player.setOnErrorListener { media, _, _ -> media.release(); true }
            player.start()
        }
    }

    @Suppress("DEPRECATION")
    private fun vibrateStaffAlert(type: String) {
        if (type !in alertTypes) return
        val pattern = when (type) {
            "waiter_called", "bill_requested" -> longArrayOf(0, 220, 80, 220)
            "product_unavailable", "kitchen_help" -> longArrayOf(0, 180, 70, 180, 70, 260)
            "staff_incident" -> longArrayOf(0, 350, 100, 350, 100, 600)
            else -> longArrayOf(0, 160, 80, 220)
        }
        val vibrator = if (Build.VERSION.SDK_INT >= 31) {
            getSystemService(VibratorManager::class.java).defaultVibrator
        } else {
            getSystemService(Vibrator::class.java)
        }
        if (!vibrator.hasVibrator()) return
        if (Build.VERSION.SDK_INT >= 26) {
            vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1))
        } else {
            vibrator.vibrate(pattern, -1)
        }
    }

    private fun alertTitle(type: String) = when (type) {
        "new_order" -> "Nuevo pedido"
        "order_ready_for_pickup" -> "Pedido listo para retirar"
        "order_unready" -> "Pedido vuelve a preparación"
        "bill_requested" -> "Cuenta solicitada"
        "payment_confirmed" -> "Pago confirmado"
        "waiter_called" -> "Llamada del cliente"
        "kitchen_help" -> "Apoyo solicitado por cocina"
        "product_unavailable" -> "Producto agotado"
        "kitchen_help_acknowledged" -> "Garzón en camino"
        "product_stockout_acknowledged" -> "Producto agotado informado"
        "bill_reopened" -> "Cuenta reabierta"
        "staff_incident" -> "Incidencia importante"
        else -> "Aviso de MenuApp"
    }

    private fun alertSoundResource(type: String): String = when (type) {
            "new_order" -> "new_order"
            "order_ready_for_pickup" -> "alert_ready"
            "order_unready" -> "alert_unready"
            "waiter_called" -> "alert_call"
            "bill_requested" -> "bill_requested"
            "payment_confirmed" -> "payment_confirmed"
            "kitchen_help" -> "alert_help"
            "product_unavailable" -> "alert_stockout"
            "staff_incident" -> "alert_stockout"
            "kitchen_help_acknowledged", "product_stockout_acknowledged" -> "alert_ack"
            else -> "alert_reopened"
        }

    private fun alertIcon(type: String): Int {
        val name = when (type) {
            "new_order" -> "ic_notice_order"
            "order_ready_for_pickup" -> "ic_notice_ready"
            "order_unready" -> "ic_notice_unready"
            "waiter_called" -> "ic_notice_call"
            "bill_requested" -> "ic_notice_bill"
            "payment_confirmed" -> "ic_notice_payment"
            "kitchen_help" -> "ic_notice_help"
            "product_unavailable" -> "ic_notice_stockout"
            "staff_incident" -> "ic_notice_stockout"
            "bill_reopened" -> "ic_notice_reopen"
            else -> "ic_notice_ack"
        }
        return resources.getIdentifier(name, "drawable", packageName)
    }

    private fun showAlert(type: String, id: String, table: String, body: String?) {
        if (!notificationManager.areNotificationsEnabled()) return
        if (type !in alertTypes) return
        val title = alertTitle(type)
        val channel = "${type}_v3"
        val detail = body ?: when (type) {
            "new_order" -> "$table · Pedido #$id"
            "order_ready_for_pickup" -> "$table · Pedido #$id"
            "order_unready" -> "$table · Pedido #$id"
            "payment_confirmed" -> "$table · Mesa disponible"
            "waiter_called" -> "$table · El cliente solicita asistencia"
            "kitchen_help" -> "$table · Revisa el aviso de cocina"
            "product_unavailable" -> body ?: "$table · Revisa la disponibilidad"
            "bill_reopened" -> "$table · Revisa la cuenta reabierta"
            "kitchen_help_acknowledged" -> "$table · El garzón va a cocina"
            "product_stockout_acknowledged" -> "$table · Servicio recibió el aviso"
            else -> "$table · El cliente solicita pagar"
        }
        val target = Uri.Builder().scheme("menuapp-alert").authority(type).appendPath(id).build()
        val launch = Intent(this, MainActivity::class.java).setAction(alertAction).setData(target)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val tap = PendingIntent.getActivity(this, 0, launch, PendingIntent.FLAG_IMMUTABLE)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, channel)
        } else {
            Notification.Builder(this).setPriority(Notification.PRIORITY_HIGH)
                .setSound(null)
                .setVibrate(longArrayOf(0))
        }
        notificationManager.notify("$type:$id", 0, builder
            .setSmallIcon(alertIcon(type).takeIf { it != 0 } ?: android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(detail)
            .setCategory(Notification.CATEGORY_EVENT)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(tap)
            .setAutoCancel(true)
            .build())
    }
}
