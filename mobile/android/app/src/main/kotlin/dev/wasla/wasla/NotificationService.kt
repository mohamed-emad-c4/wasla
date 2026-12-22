package dev.wasla.wasla

import android.app.Notification
import android.app.Person
import android.app.RemoteInput
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.util.Base64
import java.io.ByteArrayOutputStream
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import dev.wasla.wasla.core.Messages
import dev.wasla.wasla.core.NotificationItem
import dev.wasla.wasla.core.NotificationMirror
import org.json.JSONArray
import org.json.JSONObject

/** Which apps have notified, and which of them the user turned off. */
class NotificationApps(context: Context) {
    private val prefs = context.getSharedPreferences("notification_apps", Context.MODE_PRIVATE)
    fun muted(pkg: String) = !prefs.getBoolean("enabled:$pkg", true)
    fun setEnabled(pkg: String, enabled: Boolean) = prefs.edit().putBoolean("enabled:$pkg", enabled).apply()
    fun seen(pkg: String, label: String) {
        if (prefs.getString("label:$pkg", null) != label) prefs.edit().putString("label:$pkg", label).apply()
    }
    fun list(): List<Map<String, Any>> = prefs.all.entries.filter { it.key.startsWith("label:") }
        .map { val pkg = it.key.removePrefix("label:"); mapOf("pkg" to pkg, "name" to it.value.toString(), "enabled" to !muted(pkg)) }
        .sortedBy { (it["name"] as String).lowercase() }
}

/** All state is used on the main thread, where Android delivers listener callbacks. */
class NotificationService : NotificationListenerService() {
    private val mirror = NotificationMirror()
    private val main = Handler(Looper.getMainLooper())
    private lateinit var apps: NotificationApps
    /** Apps whose icon the Mac already has on this connection. */
    private val iconsSent = mutableSetOf<String>()

    override fun onCreate() { super.onCreate(); apps = NotificationApps(this) }
    override fun onListenerConnected() { instance = this; replay() }
    override fun onListenerDisconnected() {
        instance = null
        // Access was withdrawn: take everything off the Mac.
        mirror.sync(emptyList()).forEach(::send)
    }
    override fun onDestroy() { instance = null; main.removeCallbacksAndMessages(null); super.onDestroy() }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        dev.wasla.wasla.features.CallsFeature.notification(sbn)
        val item = item(sbn)
        // A notification that stops qualifying (for example it became ongoing) leaves the Mac.
        if (item == null) send(mirror.removed(sbn.key)) else mirror.post(item)?.let(::sendPost)
    }
    override fun onNotificationRemoved(sbn: StatusBarNotification) = send(mirror.removed(sbn.key))

    private fun send(message: JSONObject?) { if (message != null) ConnectionService.instance?.send(message) }

    private fun sendPost(message: JSONObject) {
        val pkg = message.optString("pkg")
        if (pkg.isNotEmpty() && iconsSent.add(pkg)) icon(pkg)?.let { send(Messages.message("notif_icon").put("pkg", pkg).put("icon", it)) }
        send(message)
    }

    private fun icon(pkg: String): String? = try {
        val drawable = packageManager.getApplicationIcon(pkg)
        // A smaller size is the fallback for a detailed icon that would not fit.
        sequenceOf(128, 64).map { size ->
            val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            drawable.setBounds(0, 0, size, size)
            drawable.draw(Canvas(bitmap))
            val bytes = ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
            bitmap.recycle()
            Base64.encodeToString(bytes, Base64.NO_WRAP)
        }.firstOrNull { it.length <= 48_000 }
    } catch (_: Exception) { null }

    private fun current(): List<StatusBarNotification> = try { activeNotifications?.toList() ?: emptyList() } catch (_: SecurityException) { emptyList() }

    fun replay() { main.post { if (instance === this) {
        iconsSent.clear()
        mirror.sync(current().mapNotNull(::item)).forEach(::sendPost)
    } } }

    fun dismiss(key: String) { main.post { if (instance === this && mirror.mirrored(key)) cancelNotification(key) } }

    fun reply(key: String, text: String, done: (Boolean) -> Unit) {
        main.post {
            val ok = try {
                val action = current().firstOrNull { it.key == key && mirror.mirrored(key) }?.let { replyAction(it.notification) }
                if (action == null) false else {
                    val inputs = action.remoteInputs
                    val results = Bundle().apply { inputs.filter { it.allowFreeFormInput }.forEach { putCharSequence(it.resultKey, text) } }
                    val intent = Intent().addFlags(Intent.FLAG_RECEIVER_FOREGROUND)
                    RemoteInput.addResultsToIntent(inputs, intent, results)
                    action.actionIntent.send(this, 0, intent)
                    true
                }
            } catch (_: Exception) { false }
            done(ok)
        }
    }

    private fun replyAction(n: Notification): Notification.Action? =
        n.actions?.firstOrNull { action -> action.actionIntent != null && action.remoteInputs?.any { it.allowFreeFormInput } == true }

    private fun item(sbn: StatusBarNotification): NotificationItem? {
        val n = sbn.notification
        val skipped = Notification.FLAG_ONGOING_EVENT or Notification.FLAG_FOREGROUND_SERVICE or
            Notification.FLAG_GROUP_SUMMARY or Notification.FLAG_LOCAL_ONLY
        if (sbn.packageName == packageName || n.flags and skipped != 0) return null
        val extras = n.extras
        if (n.category == Notification.CATEGORY_TRANSPORT || extras.containsKey(Notification.EXTRA_MEDIA_SESSION)) return null

        var title = (extras.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE) ?: extras.getCharSequence(Notification.EXTRA_TITLE))?.toString().orEmpty()
        var text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString().orEmpty()
        extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)?.takeIf { it.isNotEmpty() }?.let { lines -> text = lines.takeLast(5).joinToString("\n") }
        var fromSelf = false
        var messageTime = 0L
        @Suppress("DEPRECATION")
        val last = extras.getParcelableArray(Notification.EXTRA_MESSAGES)?.lastOrNull() as? Bundle
        if (last != null) {
            @Suppress("DEPRECATION")
            val sender = (last.getParcelable<Person>("sender_person")?.name ?: last.getCharSequence("sender"))?.toString()
            val body = last.getCharSequence("text")?.toString().orEmpty()
            fromSelf = sender == null
            messageTime = last.getLong("time")
            if (body.isNotEmpty()) text = when {
                sender == null -> "You: $body"
                extras.getBoolean(Notification.EXTRA_IS_GROUP_CONVERSATION) -> "$sender: $body"
                else -> body
            }
            if (title.isEmpty()) title = sender.orEmpty()
        }
        if (title.isBlank() && text.isBlank()) return null

        val app = try { packageManager.getApplicationLabel(packageManager.getApplicationInfo(sbn.packageName, 0)).toString() }
            catch (_: Exception) { sbn.packageName }
        apps.seen(sbn.packageName, app)
        if (apps.muted(sbn.packageName)) return null
        return NotificationItem(sbn.key, sbn.packageName, app, title, text, sbn.postTime, replyAction(n) != null,
            fromSelf, n.flags and Notification.FLAG_ONLY_ALERT_ONCE != 0, messageTime)
    }

    companion object {
        @Volatile var instance: NotificationService? = null
        fun component(context: Context) = ComponentName(context, NotificationService::class.java)
    }
}
