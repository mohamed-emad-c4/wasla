package dev.wasla.wasla.features

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.ContactsContract
import android.provider.Telephony
import android.telephony.SmsManager
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.core.Messages
import dev.wasla.wasla.core.Otp
import dev.wasla.wasla.core.Sms
import org.json.JSONObject
import java.util.concurrent.Executors

val smsPermissions = arrayOf(Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS, Manifest.permission.READ_CONTACTS)

private const val SENT = "dev.wasla.wasla.SMS_SENT"
private const val PAGE = 40
/** An older code has usually expired, and must not replace what is on the Mac's clipboard. */
private const val CODE_AGE = 5 * 60_000L

/** SMS conversations for the Mac. A message is only ever sent because the Mac asked with `sms_send`. */
class SmsFeature(private val service: ConnectionService) : Feature {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val names = HashMap<String, String>()
    /** Parts still to be confirmed for each request. */
    private val sending = HashMap<String, Int>()
    private var observing = false
    /** The newest received message already looked at for a code. Used on the worker only. */
    private var seen = -1L
    private val changed = Runnable {
        service.send(Messages.message("sms_changed"))
        worker.execute(::codes)
    }
    // One message touches the provider several times; report it once.
    private val observer = object : ContentObserver(main) {
        override fun onChange(selfChange: Boolean) {
            main.removeCallbacks(changed)
            main.postDelayed(changed, 1000)
        }
    }
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val req = intent.data?.schemeSpecificPart?.substringBefore('/') ?: return
            val left = sending[req] ?: return
            if (resultCode != Activity.RESULT_OK) {
                sending.remove(req)
                val noService = resultCode == SmsManager.RESULT_ERROR_NO_SERVICE || resultCode == SmsManager.RESULT_ERROR_RADIO_OFF
                result(req, if (noService) "no_service" else "failed")
            } else if (left == 1) {
                sending.remove(req)
                result(req, null)
            } else sending[req] = left - 1
        }
    }

    init {
        val filter = IntentFilter(SENT).apply { addDataScheme("wasla-sms") }
        service.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        observe()
    }

    private fun allowed(permission: String) = service.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    /** Permission can be granted while the service runs, so this is retried on every request. */
    private fun observe() {
        if (observing || !allowed(Manifest.permission.READ_SMS)) return
        service.contentResolver.registerContentObserver(Uri.parse("content://mms-sms/"), true, observer)
        observing = true
        worker.execute(::codes)
    }

    override fun ready() {
        observe()
        if (observing) worker.execute(::codes)
    }

    /** Sends the code of each new message. Waits, without moving on, while the Mac is away. */
    private fun codes() {
        try {
            val inbox = Telephony.Sms.Inbox.CONTENT_URI
            if (seen < 0) {
                seen = service.contentResolver.query(inbox, arrayOf(Telephony.Sms._ID), null, null, "${Telephony.Sms._ID} DESC")
                    ?.use { if (it.moveToFirst()) it.getLong(0) else 0L } ?: return
                return
            }
            if (!service.connected) return
            val columns = arrayOf(Telephony.Sms._ID, Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE)
            service.contentResolver.query(inbox, columns, "${Telephony.Sms._ID} > ?", arrayOf(seen.toString()), "${Telephony.Sms._ID} ASC")?.use { c ->
                while (c.moveToNext()) {
                    seen = c.getLong(0)
                    if (System.currentTimeMillis() - c.getLong(3) > CODE_AGE) continue
                    val code = Otp.find(c.getString(2).orEmpty()) ?: continue
                    val address = c.getString(1).orEmpty()
                    service.send(Messages.message("otp").put("code", code).put("from", name(address).ifEmpty { address }.take(100)))
                }
            }
        } catch (_: Exception) { }
    }

    override fun message(message: JSONObject) {
        val type = message.getString("type")
        val req = message.optString("req")
        when (type) {
            "sms_threads", "sms_list" -> {
                observe()
                worker.execute {
                    val reply = Messages.message(if (type == "sms_threads") "sms_thread_list" else "sms_messages").put("req", req)
                    if (!allowed(Manifest.permission.READ_SMS)) reply.put("reason", "not_allowed")
                    else try {
                        val before = if (message.has("before")) message.getLong("before") else Long.MAX_VALUE
                        if (type == "sms_threads") threads(reply, before) else messages(reply, message.getLong("thread"), before)
                    } catch (_: Exception) { reply.put("reason", "io") }
                    service.send(reply)
                }
            }
            "sms_send" -> send(req, message.optString("to"), message.optString("text"))
        }
    }

    /** The newest message of each conversation: the rows come newest first, so the first one seen wins. */
    private fun threads(reply: JSONObject, before: Long) {
        val seen = HashSet<Long>()
        val unread = HashMap<Long, Int>()
        val items = mutableListOf<JSONObject>()
        val columns = arrayOf(Telephony.Sms.THREAD_ID, Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE, Telephony.Sms.READ)
        service.contentResolver.query(Telephony.Sms.CONTENT_URI, columns, "${Telephony.Sms.TYPE} != ${Telephony.Sms.MESSAGE_TYPE_DRAFT}",
            null, "${Telephony.Sms.DATE} DESC")?.use { c ->
            while (c.moveToNext()) {
                val thread = c.getLong(0)
                if (c.getInt(4) == 0) unread[thread] = (unread[thread] ?: 0) + 1
                if (!seen.add(thread)) continue
                val time = c.getLong(3)
                if (time >= before || items.size > PAGE) continue
                val address = c.getString(1).orEmpty()
                items.add(JSONObject().put("thread", thread).put("address", address).put("name", name(address))
                    .put("snippet", c.getString(2).orEmpty().take(120)).put("time", time))
            }
        }
        items.forEach { it.put("unread", unread[it.getLong("thread")] ?: 0) }
        Sms.fill(reply, items, PAGE)
    }

    private fun messages(reply: JSONObject, thread: Long, before: Long) {
        val items = mutableListOf<JSONObject>()
        val columns = arrayOf(Telephony.Sms._ID, Telephony.Sms.BODY, Telephony.Sms.DATE, Telephony.Sms.TYPE)
        service.contentResolver.query(Telephony.Sms.CONTENT_URI, columns,
            "${Telephony.Sms.THREAD_ID} = ? AND ${Telephony.Sms.DATE} < ? AND ${Telephony.Sms.TYPE} != ${Telephony.Sms.MESSAGE_TYPE_DRAFT}",
            arrayOf(thread.toString(), before.toString()), "${Telephony.Sms.DATE} DESC")?.use { c ->
            while (items.size <= PAGE && c.moveToNext()) {
                items.add(JSONObject().put("id", c.getLong(0)).put("body", c.getString(1).orEmpty().take(Sms.MAX_TEXT))
                    .put("time", c.getLong(2)).put("out", c.getInt(3) != Telephony.Sms.MESSAGE_TYPE_INBOX))
            }
        }
        Sms.fill(reply, items, PAGE)
    }

    private fun name(address: String): String = names.getOrPut(address) {
        if (address.isEmpty() || !allowed(Manifest.permission.READ_CONTACTS)) return ""
        val uri = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(address))
        try {
            service.contentResolver.query(uri, arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null }.orEmpty().take(100)
        } catch (_: Exception) { "" }
    }

    private fun send(req: String, to: String, text: String) {
        val number = Sms.number(to)
        if (!allowed(Manifest.permission.SEND_SMS)) return result(req, "not_allowed")
        if (number == null || text.isEmpty() || text.length > Sms.MAX_TEXT) return result(req, "invalid")
        // A request the Mac repeats must not become a second paid message.
        if (req.isEmpty() || req in sending) return
        try {
            var sms = service.getSystemService(SmsManager::class.java)
            val preferred = SmsManager.getDefaultSmsSubscriptionId()
            if (preferred >= 0) sms = sms.createForSubscriptionId(preferred)
            val parts = sms.divideMessage(text)
            sending[req] = parts.size
            val confirmations = ArrayList(parts.indices.map { index ->
                PendingIntent.getBroadcast(service, 0, Intent(SENT, Uri.fromParts("wasla-sms", "$req/$index", null)).setPackage(service.packageName),
                    PendingIntent.FLAG_ONE_SHOT or PendingIntent.FLAG_IMMUTABLE)
            })
            sms.sendMultipartTextMessage(number, null, parts, confirmations, null)
        } catch (_: Exception) {
            sending.remove(req)
            result(req, "failed")
        }
    }

    private fun result(req: String, reason: String?) {
        val reply = Messages.message("sms_result").put("req", req).put("ok", reason == null)
        if (reason != null) reply.put("reason", reason)
        service.send(reply)
    }

    override fun close() {
        main.removeCallbacks(changed)
        service.contentResolver.unregisterContentObserver(observer)
        service.unregisterReceiver(receiver)
        worker.shutdownNow()
    }
}
