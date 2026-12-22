package dev.wasla.wasla.features

import android.Manifest
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.CallLog
import android.provider.ContactsContract
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.telecom.TelecomManager
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.core.Messages
import dev.wasla.wasla.core.Sms
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executors

val phoneBookPermissions = arrayOf(Manifest.permission.READ_CALL_LOG, Manifest.permission.READ_CONTACTS, Manifest.permission.CALL_PHONE)

private const val CALLS = 50
private const val CONTACTS = 60

/** The call log, contact search and starting a call for the Mac (F33, F34). Nothing is called unless the Mac asks. */
class PhoneBookFeature(private val service: ConnectionService) : Feature {
    private val worker = Executors.newSingleThreadExecutor()
    private fun allowed(permission: String) = service.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    override fun message(message: JSONObject) {
        val req = message.optString("req")
        when (message.getString("type")) {
            "calls_list" -> answer("calls", req, Manifest.permission.READ_CALL_LOG) { reply ->
                calls(reply, if (message.has("before")) message.getLong("before") else Long.MAX_VALUE)
            }
            "contacts_search" -> answer("contacts", req, Manifest.permission.READ_CONTACTS) { reply ->
                contacts(reply, message.optString("query").trim().take(100))
            }
            "call_dial" -> dial(req, message.optString("number"))
        }
    }

    private fun answer(type: String, req: String, permission: String, fill: (JSONObject) -> Unit) {
        worker.execute {
            val reply = Messages.message(type).put("req", req)
            if (!allowed(permission)) reply.put("reason", "not_allowed")
            else try { fill(reply) } catch (_: Exception) { reply.put("reason", "io") }
            service.send(reply)
        }
    }

    private fun calls(reply: JSONObject, before: Long) {
        val items = mutableListOf<JSONObject>()
        val names = HashMap<String, String>()
        val columns = arrayOf(CallLog.Calls._ID, CallLog.Calls.NUMBER, CallLog.Calls.CACHED_NAME, CallLog.Calls.TYPE, CallLog.Calls.DATE, CallLog.Calls.DURATION)
        service.contentResolver.query(CallLog.Calls.CONTENT_URI, columns, "${CallLog.Calls.DATE} < ?", arrayOf(before.toString()), "${CallLog.Calls.DATE} DESC")?.use { c ->
            while (items.size <= CALLS && c.moveToNext()) {
                val number = c.getString(1).orEmpty().take(40)
                val name = c.getString(2).orEmpty().ifEmpty { names.getOrPut(number) { name(number) } }
                val type = when (c.getInt(3)) {
                    CallLog.Calls.INCOMING_TYPE -> "incoming"
                    CallLog.Calls.OUTGOING_TYPE -> "outgoing"
                    CallLog.Calls.MISSED_TYPE -> "missed"
                    CallLog.Calls.REJECTED_TYPE -> "rejected"
                    CallLog.Calls.BLOCKED_TYPE -> "blocked"
                    else -> "other"
                }
                items.add(JSONObject().put("id", c.getLong(0)).put("number", number).put("name", name.take(100)).put("type", type)
                    .put("time", c.getLong(4)).put("duration", c.getLong(5)))
            }
        }
        Sms.fill(reply, items, CALLS)
    }

    private fun name(number: String): String {
        if (number.isEmpty() || !allowed(Manifest.permission.READ_CONTACTS)) return ""
        val uri = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(number))
        return try {
            service.contentResolver.query(uri, arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null }.orEmpty()
        } catch (_: Exception) { "" }
    }

    /** Android's own search, so names in any language and parts of numbers both work. */
    private fun contacts(reply: JSONObject, query: String) {
        val uri = if (query.isEmpty()) Phone.CONTENT_URI else Uri.withAppendedPath(Phone.CONTENT_FILTER_URI, Uri.encode(query))
        val columns = arrayOf(Phone.CONTACT_ID, Phone.DISPLAY_NAME_PRIMARY, Phone.NUMBER, Phone.TYPE, Phone.LABEL)
        val found = LinkedHashMap<Long, Pair<String, LinkedHashMap<String, JSONObject>>>()
        var more = false
        service.contentResolver.query(uri, columns, null, null, "${Phone.STARRED} DESC, ${Phone.DISPLAY_NAME_PRIMARY} COLLATE LOCALIZED")?.use { c ->
            while (c.moveToNext()) {
                val id = c.getLong(0)
                if (id !in found && found.size == CONTACTS) { more = true; continue }
                val number = c.getString(2) ?: continue
                val entry = found.getOrPut(id) { c.getString(1).orEmpty().take(100) to LinkedHashMap() }
                // The same number is often stored once per account, written differently.
                val key = number.filter { it.isDigit() }.takeLast(9)
                if (entry.second.size < 8) entry.second.putIfAbsent(key, JSONObject().put("number", number.take(40))
                    .put("label", Phone.getTypeLabel(service.resources, c.getInt(3), c.getString(4)).toString().take(30)))
            }
        }
        val items = found.map { (id, entry) ->
            JSONObject().put("id", id).put("name", entry.first).put("numbers", JSONArray(entry.second.values.toList()))
        }
        Sms.fill(reply, items, CONTACTS)
        if (more) reply.put("more", true)
    }

    private fun dial(req: String, raw: String) {
        fun result(reason: String?) {
            val reply = Messages.message("call_dialed").put("req", req).put("ok", reason == null)
            if (reason != null) reply.put("reason", reason)
            service.send(reply)
        }
        if (!allowed(Manifest.permission.CALL_PHONE)) return result("not_allowed")
        // Plain numbers only: codes with * or # can change settings on the line.
        val number = Sms.number(raw)?.takeIf { '*' !in it && '#' !in it } ?: return result("invalid")
        try {
            service.getSystemService(TelecomManager::class.java).placeCall(Uri.fromParts("tel", number, null), Bundle())
            result(null)
        } catch (_: Exception) { result("failed") }
    }

    override fun close() { worker.shutdownNow() }
}
