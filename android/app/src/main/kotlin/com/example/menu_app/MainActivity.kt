package com.example.menu_app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val alertAction = "com.example.menu_app.OPEN_ALERT"
    private var ordersChannel: MethodChannel? = null
    private val serviceChannel = "incoming_orders"
    private val waiterChannel = "waiter_calls"
    private val billChannel = "bills_requested"
    private val paymentChannel = "payments_confirmed"
    private val kitchenHelpChannel = "kitchen_help_v1"
    private val stockoutChannel = "stock_out_v1"
    private val serviceVibration = longArrayOf(0, 180, 90, 220)
    private val paymentVibration = longArrayOf(0, 100, 75, 100, 75, 260)
    private val paymentSound get() = Uri.parse("android.resource://$packageName/raw/payment_confirmed")
    private val billSound get() = Uri.parse("android.resource://$packageName/raw/bill_requested")
    private val orderSound get() = Uri.parse("android.resource://$packageName/raw/new_order")
    private val waiterSound get() = Uri.parse("android.resource://$packageName/raw/waiter_bell")
    private val kitchenHelpSound get() = Uri.parse("android.resource://$packageName/raw/waiter_bell")
    private val stockoutSound get() = Uri.parse("android.resource://$packageName/raw/new_order")
    private val notificationManager get() = getSystemService(NotificationManager::class.java)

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
                        createChannel(serviceChannel, "Pedidos nuevos", orderSound, serviceVibration)
                        createChannel(waiterChannel, "Llamadas al mesero", waiterSound, serviceVibration)
                        createChannel(billChannel, "Solicitudes de pago", billSound, serviceVibration)
                        createChannel(paymentChannel, "Pagos confirmados", paymentSound, paymentVibration)
                        createChannel(kitchenHelpChannel, "Avisos de cocina", kitchenHelpSound, serviceVibration)
                        createChannel(stockoutChannel, "Productos agotados", stockoutSound, paymentVibration)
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

    private fun createChannel(id: String, name: String, sound: Uri, vibration: LongArray) {
        val channel = NotificationChannel(id, name, NotificationManager.IMPORTANCE_HIGH)
        channel.setSound(sound, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build())
        channel.vibrationPattern = vibration
        notificationManager.createNotificationChannel(channel)
    }

    private fun showAlert(type: String, id: String, table: String, body: String?) {
        if (!notificationManager.areNotificationsEnabled()) return
        val title = when (type) {
            "new_order" -> "Nuevo pedido"
            "order_ready_for_pickup" -> "Pedido listo para retirar"
            "order_unready" -> "Pedido vuelve a preparación"
            "bill_requested" -> "Pago solicitado"
            "payment_confirmed" -> "Pago confirmado"
            "waiter_called" -> "Llamada al mesero"
            "kitchen_help" -> "La cocina necesita apoyo"
            "product_unavailable" -> "Producto agotado"
            else -> return
        }
        val channel = when (type) {
            "bill_requested" -> billChannel
            "payment_confirmed" -> paymentChannel
            "waiter_called" -> waiterChannel
            "kitchen_help" -> kitchenHelpChannel
            "product_unavailable" -> stockoutChannel
            else -> serviceChannel
        }
        val detail = when (type) {
            "new_order" -> "$table · Pedido #$id"
            "order_ready_for_pickup" -> "$table · Pedido #$id"
            "order_unready" -> "$table · Pedido #$id"
            "payment_confirmed" -> "$table · Mesa disponible"
            "waiter_called" -> "$table · El cliente solicita asistencia"
            "kitchen_help" -> "$table · Revisa el aviso de cocina"
            "product_unavailable" -> body ?: "$table · Revisa la disponibilidad"
            else -> "$table · El cliente solicita pagar"
        }
        val target = Uri.Builder().scheme("menuapp-alert").authority(type).appendPath(id).build()
        val launch = Intent(this, MainActivity::class.java).setAction(alertAction).setData(target)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val tap = PendingIntent.getActivity(this, 0, launch, PendingIntent.FLAG_IMMUTABLE)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, channel)
        } else {
            val sound = when (channel) {
                billChannel -> billSound
                paymentChannel -> paymentSound
                waiterChannel -> waiterSound
                else -> orderSound
            }
            Notification.Builder(this).setPriority(Notification.PRIORITY_HIGH)
                .setSound(sound)
                .setVibrate(if (channel == paymentChannel) paymentVibration else serviceVibration)
        }
        notificationManager.notify("$type:$id", 0, builder
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(detail)
            .setCategory(Notification.CATEGORY_EVENT)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(tap)
            .setAutoCancel(true)
            .build())
    }
}
