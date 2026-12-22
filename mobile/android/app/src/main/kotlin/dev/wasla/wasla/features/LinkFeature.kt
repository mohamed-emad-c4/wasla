package dev.wasla.wasla.features

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import dev.wasla.wasla.R
import dev.wasla.wasla.core.Links
import org.json.JSONObject

/** Android does not let a background app open the browser, so a link arrives as a notification to tap. */
class LinkFeature(private val context: Context) : Feature {
    private val notifications = context.getSystemService(NotificationManager::class.java)
    init { notifications.createNotificationChannel(NotificationChannel("links", "Links from Mac", NotificationManager.IMPORTANCE_HIGH)) }
    override fun message(message: JSONObject) {
        if (message.getString("type") != "link_open") return
        val url = message.optString("url")
        if (!Links.isWeb(url)) return
        val open = PendingIntent.getActivity(context, 30, Intent(Intent.ACTION_VIEW, Uri.parse(url)), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        notifications.notify(43, Notification.Builder(context, "links").setSmallIcon(R.drawable.ic_connection)
            .setContentTitle("Open link from your Mac").setContentText(url).setContentIntent(open).setAutoCancel(true).build())
    }
}
