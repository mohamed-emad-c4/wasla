package dev.wasla.wasla

import android.app.Activity
import android.app.NotificationManager
import android.content.Intent
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Flutter side of the phone notification settings. */
fun registerNotificationChannel(activity: Activity, messenger: BinaryMessenger) {
    val apps = NotificationApps(activity)
    // Turning one app off reads the list again; the icons do not change meanwhile.
    val icons = mutableMapOf<String, String?>()
    MethodChannel(messenger, "dev.wasla/notifications").setMethodCallHandler { call, result ->
        try {
            when (call.method) {
                "access" -> result.success(activity.getSystemService(NotificationManager::class.java)
                    .isNotificationListenerAccessGranted(NotificationService.component(activity)))
                "openAccess" -> {
                    val detail = Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                        .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, NotificationService.component(activity).flattenToString())
                    try {
                        if (android.os.Build.VERSION.SDK_INT >= 30) activity.startActivity(detail)
                        else activity.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    } catch (_: android.content.ActivityNotFoundException) {
                        activity.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    }
                    result.success(null)
                }
                "apps" -> result.success(apps.list().map { app ->
                    val pkg = app["pkg"] as String
                    app + ("icon" to icons.getOrPut(pkg) { AppIconPng.of(activity.packageManager, pkg, 96, 64) })
                })
                "setApp" -> {
                    apps.setEnabled(call.argument<String>("pkg")!!, call.argument<Boolean>("enabled")!!)
                    NotificationService.instance?.replay()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) { result.error("wasla", e.message ?: "Unable to complete request", null) }
    }
}
