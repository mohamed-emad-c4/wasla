package dev.wasla.wasla.features

import android.Manifest
import android.app.Activity
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.telephony.SmsManager
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.MainActivity
import dev.wasla.wasla.R
import dev.wasla.wasla.core.Messages
import dev.wasla.wasla.core.Schedule
import dev.wasla.wasla.core.Scheduled
import org.json.JSONObject
import java.io.File
import java.text.DateFormat
import java.util.Date
import java.util.concurrent.Executors

private const val DUE = "dev.wasla.wasla.SCHEDULE_DUE"
private const val SEND_NOW = "dev.wasla.wasla.SCHEDULE_SEND_NOW"
private const val CANCEL = "dev.wasla.wasla.SCHEDULE_CANCEL"
private const val RESULT = "dev.wasla.wasla.SCHEDULE_RESULT"

/**
 * Sends scheduled messages at their time, with or without the Mac and the connection (F35).
 * The list and every state change live in [Schedule]; only an alarm or the user's "Send now" reaches the radio.
 */
object ScheduledSms {
    private var store: Schedule? = null
    private val worker = Executors.newSingleThreadExecutor()

    @Synchronized fun schedule(context: Context): Schedule =
        store ?: Schedule(File(context.applicationContext.filesDir, "scheduled.json")).also { store = it }

    private fun alarms(context: Context) = context.getSystemService(AlarmManager::class.java)
    private fun notifications(context: Context) = context.getSystemService(NotificationManager::class.java).apply {
        createNotificationChannel(NotificationChannel("scheduled", "Scheduled messages", NotificationManager.IMPORTANCE_HIGH))
    }
    private fun intent(context: Context, action: String, path: String) =
        Intent(context, ScheduleReceiver::class.java).setAction(action).setData(Uri.fromParts("wasla-sched", path, null))
    private fun pending(context: Context, action: String, path: String) =
        PendingIntent.getBroadcast(context, 0, intent(context, action, path), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    /** Sends whatever is due, sets the alarms again and tells the Mac. Safe to call at any time. */
    fun run(context: Context, done: () -> Unit = {}) {
        val app = context.applicationContext
        worker.execute {
            try {
                val schedule = schedule(app)
                val now = System.currentTimeMillis()
                schedule.recover(now)
                schedule.due(now).forEach { send(app, it) }
                schedule.list().filter { it.state == "missed" }.forEach { ask(app, it) }
                arm(app)
                changed(app)
            } catch (_: Exception) {
            } finally { done() }
        }
    }

    private fun arm(context: Context) {
        val alarms = alarms(context)
        val exact = Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()
        schedule(context).list().filter { it.state == "pending" }.forEach {
            val alarm = pending(context, DUE, it.id)
            // Both kinds wake the phone out of Doze; only the exact one is on the minute.
            if (exact) alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, it.at, alarm)
            else alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, it.at, alarm)
        }
    }

    private fun send(context: Context, item: Scheduled) {
        val schedule = schedule(context)
        val now = System.currentTimeMillis()
        if (context.checkSelfPermission(Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) {
            schedule.failed(item.id, "not_allowed", now); report(context, item.id); return
        }
        try {
            var sms = context.getSystemService(SmsManager::class.java)
            val preferred = SmsManager.getDefaultSmsSubscriptionId()
            if (preferred >= 0) sms = sms.createForSubscriptionId(preferred)
            val parts = sms.divideMessage(item.text)
            schedule.started(item.id, parts.size)
            val confirmations = ArrayList(parts.indices.map { pending(context, RESULT, "${item.id}/$it") })
            sms.sendMultipartTextMessage(item.to, null, parts, confirmations, null)
        } catch (_: Exception) {
            schedule.failed(item.id, "failed", now); report(context, item.id)
        }
    }

    private fun title(item: Scheduled) = item.name.ifEmpty { item.to }
    private fun show(context: Context, id: String, title: String, text: String, actions: List<Notification.Action> = emptyList()) {
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val builder = Notification.Builder(context, "scheduled").setSmallIcon(R.drawable.ic_connection)
            .setContentTitle(title).setContentText(text).setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(open).setAutoCancel(true).setOnlyAlertOnce(true)
        actions.forEach { builder.addAction(it) }
        notifications(context).notify(id, 50, builder.build())
    }
    private fun ask(context: Context, item: Scheduled) {
        val due = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(item.at))
        show(context, item.id, "Not sent: message to ${title(item)}", "It was due $due. Send it now?\n${item.text}", listOf(
            Notification.Action.Builder(null, "Send now", pending(context, SEND_NOW, item.id)).build(),
            Notification.Action.Builder(null, "Cancel", pending(context, CANCEL, item.id)).build()))
    }
    private fun report(context: Context, id: String) {
        val item = schedule(context).get(id) ?: return
        when {
            item.state == "sent" -> show(context, id, "Scheduled message sent", "To ${title(item)}: ${item.text}")
            item.state == "failed" -> show(context, id, "Scheduled message not sent", "To ${title(item)}. Check it in Messages before sending again.")
        }
    }

    fun changed(context: Context) {
        schedule(context).frames().forEach { ConnectionService.instance?.send(it) }
    }

    fun cancel(context: Context, id: String, done: (Boolean) -> Unit = {}) {
        val app = context.applicationContext
        worker.execute {
            val removed = try { schedule(app).remove(id) } catch (_: Exception) { false }
            if (removed) {
                alarms(app).cancel(pending(app, DUE, id))
                notifications(app).cancel(id, 50)
            }
            changed(app)
            done(removed)
        }
    }

    fun sendNow(context: Context, id: String, done: () -> Unit = {}) {
        val app = context.applicationContext
        worker.execute {
            try {
                notifications(app).cancel(id, 50)
                schedule(app).sendMissed(id, System.currentTimeMillis())?.let { send(app, it) }
                changed(app)
            } catch (_: Exception) {
            } finally { done() }
        }
    }

    fun add(context: Context, message: JSONObject) {
        val app = context.applicationContext
        worker.execute {
            val error = try {
                if (app.checkSelfPermission(Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) "not_allowed"
                else schedule(app).add(message.optString("id"), message.optString("to"), message.optString("name"),
                    message.optString("text"), message.optLong("at"), System.currentTimeMillis())
            } catch (_: Exception) { "failed" }
            if (error == null) try { arm(app) } catch (_: Exception) { }
            changed(app)
            // The answer to this request, after the list that goes with it.
            val reply = Messages.message("sched_state").put("req", message.optString("req"))
            if (error != null) reply.put("error", error)
            ConnectionService.instance?.send(reply)
        }
    }

    internal fun result(context: Context, path: String, code: Int) {
        val app = context.applicationContext
        val id = path.substringBefore('/')
        val schedule = schedule(app)
        val now = System.currentTimeMillis()
        if (code != Activity.RESULT_OK) {
            val noService = code == SmsManager.RESULT_ERROR_NO_SERVICE || code == SmsManager.RESULT_ERROR_RADIO_OFF
            schedule.failed(id, if (noService) "no_service" else "failed", now)
            report(app, id); changed(app)
        } else if (schedule.confirmed(id, now)) { report(app, id); changed(app) }
    }

    internal fun handle(context: Context, intent: Intent, code: Int, done: () -> Unit) {
        val path = intent.data?.schemeSpecificPart.orEmpty()
        when (intent.action) {
            DUE -> run(context, done)
            SEND_NOW -> sendNow(context, path, done)
            CANCEL -> cancel(context, path) { done() }
            RESULT -> { val app = context.applicationContext; worker.execute { try { result(app, path, code) } catch (_: Exception) { } finally { done() } } }
            else -> done()
        }
    }
}

/** Not exported: only Wasla's own alarms, notification buttons and send results arrive here. */
class ScheduleReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val result = goAsync()
        ScheduledSms.handle(context, intent, resultCode) { result.finish() }
    }
}

/** The Mac's side of scheduling. */
class ScheduleFeature(private val service: ConnectionService) : Feature {
    init { ScheduledSms.run(service) }
    override fun ready() = ScheduledSms.run(service)
    override fun message(message: JSONObject) {
        when (message.getString("type")) {
            "sched_add" -> ScheduledSms.add(service, message)
            "sched_cancel" -> ScheduledSms.cancel(service, message.optString("id"))
            "sched_send_now" -> ScheduledSms.sendNow(service, message.optString("id"))
            "sched_list" -> ScheduledSms.run(service)
        }
    }
}
