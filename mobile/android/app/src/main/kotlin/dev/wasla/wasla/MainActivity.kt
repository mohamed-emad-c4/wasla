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
        MethodChannel(engine.dartExecutor.binaryMessenger, "dev.wasla/files").setMethodCallHandler { call, result ->
            try {
                val access = FileAccess(this)
                when (call.method) {
                    "status" -> result.success(mapOf("supported" to access.supported, "allowed" to access.allowed, "enabled" to access.enabled))
                    "setEnabled" -> {
                        access.enabled = call.arguments as Boolean
                        if (!access.enabled) ConnectionService.instance?.browsingDisabled()
                        result.success(null)
                    }
                    "openAccess" -> {
                        if (access.supported) {
                            try { startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:$packageName"))) }
                            catch (_: android.content.ActivityNotFoundException) { startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)) }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) { result.error("wasla", e.message, null) }
        }
        registerNotificationChannel(this, engine.dartExecutor.binaryMessenger)
        dev.wasla.wasla.features.registerFeatureChannel(this, engine.dartExecutor.binaryMessenger)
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
                        ConnectionService.instance?.unpair() ?: run {
                            val storage = TransferStorage(this)
                            PairingStore(this).clear()
                            Thread {
                                try { storage.cleanupPending(true) } catch (_: Exception) { }
                                storage.root.listFiles()?.forEach { it.delete() }
                            }.start()
                        }
                        result.success(null)
                    }
                    "cancelTransfer" -> {
                        val id = (call.arguments as? String) ?: (call.arguments as Map<*, *>)["id"] as String
                        require(java.util.UUID.fromString(id).toString() == id)
                        ConnectionService.instance?.cancelTransfer(id)
                        result.success(null)
                    }
                    "clearTransfers" -> { ConnectionService.instance?.clearTransfers(); result.success(null) }
                    "openDownloads" -> { startActivity(Intent(android.app.DownloadManager.ACTION_VIEW_DOWNLOADS)); result.success(null) }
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
        "status" to "Connecting", "transfers" to emptyList<Map<String, Any?>>(), "batteryExempt" to getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName))
    override fun onDestroy() { ConnectionService.sink = null; super.onDestroy() }
}
