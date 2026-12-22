package dev.wasla.wasla.features

import android.Manifest
import android.app.Activity
import android.app.StatusBarManager
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.os.Build
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.FileAccess
import dev.wasla.wasla.R
import dev.wasla.wasla.core.Messages
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

private val callPermissions = arrayOf(Manifest.permission.READ_PHONE_STATE, Manifest.permission.ANSWER_PHONE_CALLS)

/** The buttons and switches Flutter shows for the features. */
fun registerFeatureChannel(activity: Activity, messenger: BinaryMessenger) {
    MethodChannel(messenger, "dev.wasla/features").setMethodCallHandler { call, result ->
        try {
            when (call.method) {
                "status" -> result.success(mapOf("tileRequest" to (Build.VERSION.SDK_INT >= 33),
                    "autoPhotos" to AutoPhotosSettings(activity).enabled, "filesAllowed" to FileAccess(activity).allowed,
                    "callsAllowed" to callPermissions.all { activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED },
                    "smsAllowed" to smsPermissions.all { activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED },
                    "phoneBookAllowed" to phoneBookPermissions.all { activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED },
                    "scheduled" to ScheduledSms.schedule(activity).list().map {
                        mapOf("id" to it.id, "to" to it.name.ifEmpty { it.to }, "text" to it.text, "at" to it.at, "state" to it.state)
                    }))
                "setAutoPhotos" -> {
                    AutoPhotosSettings(activity).enabled = call.arguments as Boolean
                    ConnectionService.instance?.autoPhotosChanged()
                    result.success(null)
                }
                "scan" -> { activity.startActivity(Intent(activity, ScanActivity::class.java)); result.success(null) }
                "allowCalls" -> { activity.requestPermissions(callPermissions, 43); result.success(null) }
                "allowSms" -> { activity.requestPermissions(smsPermissions, 44); result.success(null) }
                "allowPhoneBook" -> { activity.requestPermissions(phoneBookPermissions, 45); result.success(null) }
                // Answered when the list has changed, so the screen can read it again.
                "cancelScheduled" -> ScheduledSms.cancel(activity, call.arguments as String) { activity.runOnUiThread { result.success(null) } }
                "sendScheduled" -> ScheduledSms.sendNow(activity, call.arguments as String) { activity.runOnUiThread { result.success(null) } }
                "remote" -> {
                    val service = ConnectionService.instance
                    if (service == null || !service.connected) result.error("wasla", "Not connected to your Mac.", null)
                    else { service.send(Messages.message("remote").put("action", call.arguments as String)); result.success(null) }
                }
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
