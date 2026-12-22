package dev.wasla.wasla

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import dev.wasla.wasla.core.Pairing
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        EventChannel(engine.dartExecutor.binaryMessenger, "dev.wasla/connection/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink) { ConnectionService.sink = sink; sink.success(snapshot()) }
            override fun onCancel(arguments: Any?) { ConnectionService.sink = null }
        })
        MethodChannel(engine.dartExecutor.binaryMessenger, "dev.wasla/connection").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "state" -> result.success(snapshot())
                    "pair" -> {
                        val scan = call.arguments as String
                        Pairing.parse(scan)
                        requestNotifications()
                        ConnectionService.start(this, scan)
                        result.success(null)
                    }
                    "unpair" -> {
                        ConnectionService.instance?.unpair() ?: PairingStore(this).clear()
                        result.success(null)
                    }
                    "battery" -> {
                        startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
                        result.success(null)
                    }
                    "notifications" -> { requestNotifications(); result.success(null) }
                    "cameraSettings" -> { startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))); result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                val message = if (call.method == "pair") "Could not start pairing. Scan a fresh pairing QR code from Wasla on your Mac and try again." else e.message ?: "Unable to complete request"
                result.error("wasla", message, null)
            }
        }
        if (PairingStore(this).read() != null) ConnectionService.start(this)
    }
    private fun requestNotifications() {
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 42)
    }
    private fun snapshot(): Map<String, Any?> = ConnectionService.instance?.snapshot() ?: mapOf(
        "paired" to (PairingStore(this).read() != null), "name" to PairingStore(this).read()?.name,
        "status" to "Connecting", "batteryExempt" to getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName))
    override fun onDestroy() { ConnectionService.sink = null; super.onDestroy() }
}
