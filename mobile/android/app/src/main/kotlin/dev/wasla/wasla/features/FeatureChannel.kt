package dev.wasla.wasla.features

import android.app.Activity
import android.app.StatusBarManager
import android.content.ComponentName
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.FileAccess
import dev.wasla.wasla.R
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** The buttons and switches Flutter shows for the features. */
fun registerFeatureChannel(activity: Activity, messenger: BinaryMessenger) {
    MethodChannel(messenger, "dev.wasla/features").setMethodCallHandler { call, result ->
        try {
            when (call.method) {
                "status" -> result.success(mapOf("tileRequest" to (Build.VERSION.SDK_INT >= 33),
                    "autoPhotos" to AutoPhotosSettings(activity).enabled, "filesAllowed" to FileAccess(activity).allowed))
                "setAutoPhotos" -> {
                    AutoPhotosSettings(activity).enabled = call.arguments as Boolean
                    ConnectionService.instance?.autoPhotosChanged()
                    result.success(null)
                }
                "scan" -> { activity.startActivity(Intent(activity, ScanActivity::class.java)); result.success(null) }
                "sendClipboard" -> { activity.startActivity(Intent(activity, ClipboardActivity::class.java)); result.success(null) }
                "addClipboardTile" -> {
                    if (Build.VERSION.SDK_INT >= 33) activity.getSystemService(StatusBarManager::class.java).requestAddTileService(
                        ComponentName(activity, ClipboardTile::class.java), "Send clipboard",
                        Icon.createWithResource(activity, R.drawable.ic_connection), activity.mainExecutor) { }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) { result.error("wasla", e.message, null) }
    }
}
