package dev.wasla.wasla.core

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/**
 * Messages waiting for their time (F35). A message is marked `sending` on disk BEFORE it is handed to the radio,
 * so a crash or a reboot can leave it unconfirmed but can never send it a second time.
 */
data class Scheduled(val id: String, val to: String, val name: String, val text: String, val at: Long,
                     val state: String = "pending", val reason: String? = null, val changed: Long = 0,
                     val parts: Int = 0, val confirmed: Int = 0) {
    fun json() = JSONObject().put("id", id).put("to", to).put("name", name).put("text", text).put("at", at).put("state", state)
        .apply { reason?.let { put("reason", it) } }
}

class Schedule(private val file: File) {
    private val items = linkedMapOf<String, Scheduled>()

    init {
        if (file.exists()) try {
            val array = JSONArray(file.readText())
            for (i in 0 until array.length()) {
                val m = array.getJSONObject(i)
                val item = Scheduled(m.getString("id"), m.getString("to"), m.optString("name"), m.getString("text"), m.getLong("at"),
                    m.getString("state"), m.optString("reason").ifEmpty { null }, m.optLong("changed"), m.optInt("parts"), m.optInt("confirmed"))
                items[item.id] = item
            }
        } catch (_: Exception) {
            // Keep the unreadable file for a person to look at, and send nothing from it.
            file.renameTo(File(file.path + ".bad-" + System.currentTimeMillis()))
            items.clear()
        }
    }

    private fun save() {
        val array = JSONArray()
        items.values.forEach { array.put(it.json().put("changed", it.changed).put("parts", it.parts).put("confirmed", it.confirmed)) }
        val temp = File(file.path + ".tmp")
        temp.outputStream().use { it.write(array.toString().toByteArray()); it.fd.sync() }
        Files.move(temp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
    }

    /** A failed write must leave memory as it was, so nothing is sent that the disk does not know about. */
    private fun put(item: Scheduled): Scheduled {
        val old = items.put(item.id, item)
        try { save() } catch (e: Exception) { if (old == null) items.remove(item.id) else items[item.id] = old; throw e }
        return item
    }

    @Synchronized fun list(): List<Scheduled> = items.values.sortedBy { it.at }
    @Synchronized fun get(id: String) = items[id]

    /** Null when accepted, otherwise why not. The same id twice is accepted once. */
    @Synchronized fun add(id: String, to: String, name: String, text: String, at: Long, now: Long): String? {
        if (id in items) return null
        val number = Sms.number(to)
        if (id.isEmpty() || number == null || text.isEmpty() || text.length > Sms.MAX_TEXT) return "invalid"
        if (at < now + 30_000 || at > now + 366L * DAY) return "bad_time"
        if (items.values.count { it.state == "pending" || it.state == "missed" } >= 50) return "too_many"
        put(Scheduled(id, number, name.take(100), text, at, changed = now))
        return null
    }

    /** Cancels a waiting message, or clears a finished one. A message already on its way cannot be taken back. */
    @Synchronized fun remove(id: String): Boolean {
        val item = items[id] ?: return false
        if (item.state == "sending") return false
        items.remove(id)
        try { save() } catch (e: Exception) { items[id] = item; throw e }
        return true
    }

    /** The messages to send now, each already marked `sending`. Ones that are too late become `missed`. */
    @Synchronized fun due(now: Long): List<Scheduled> {
        val result = mutableListOf<Scheduled>()
        for (item in items.values.filter { it.state == "pending" && it.at <= now }.sortedBy { it.at }) {
            if (now - item.at > LATE) put(item.copy(state = "missed", changed = now))
            else result.add(put(item.copy(state = "sending", changed = now)))
        }
        return result
    }

    /** The user's own "Send now" on a missed message. */
    @Synchronized fun sendMissed(id: String, now: Long): Scheduled? {
        val item = items[id]?.takeIf { it.state == "missed" } ?: return null
        return put(item.copy(state = "sending", changed = now))
    }

    @Synchronized fun started(id: String, parts: Int) {
        items[id]?.takeIf { it.state == "sending" }?.let { put(it.copy(parts = parts, confirmed = 0)) }
    }

    @Synchronized fun failed(id: String, reason: String, now: Long) {
        items[id]?.takeIf { it.state == "sending" }?.let { put(it.copy(state = "failed", reason = reason, changed = now)) }
    }

    /** One part was accepted by the network. True once the whole message is sent. */
    @Synchronized fun confirmed(id: String, now: Long): Boolean {
        val item = items[id]?.takeIf { it.state == "sending" || it.state == "failed" && it.reason == "unconfirmed" } ?: return false
        val count = item.confirmed + 1
        if (count < item.parts) { put(item.copy(confirmed = count)); return false }
        put(item.copy(state = "sent", reason = null, confirmed = count, changed = now))
        return true
    }

    /** A send with no answer is reported as such, never retried. Old finished entries are dropped. */
    @Synchronized fun recover(now: Long): Boolean {
        var changed = false
        for (item in items.values.filter { it.state == "sending" && now - it.changed > UNCONFIRMED }) {
            put(item.copy(state = "failed", reason = "unconfirmed", changed = now)); changed = true
        }
        val finished = items.values.filter { it.state == "sent" || it.state == "failed" }.sortedByDescending { it.changed }
        val old = finished.filterIndexed { index, item -> index >= 20 || now - item.changed > 30 * DAY }
        if (old.isNotEmpty()) { old.forEach { items.remove(it.id) }; save(); changed = true }
        return changed
    }

    /** The list for the Mac, in frames that fit. */
    fun frames(): List<JSONObject> {
        val frames = mutableListOf<JSONObject>()
        var part = JSONArray(); var size = 0
        for (item in list()) {
            val json = item.json(); val bytes = json.toString().toByteArray().size + 1
            if (size + bytes > 60_000 && part.length() > 0) {
                frames.add(Messages.message("sched_state").put("items", part).put("more", true)); part = JSONArray(); size = 0
            }
            part.put(json); size += bytes
        }
        frames.add(Messages.message("sched_state").put("items", part).put("more", false))
        return frames
    }

    companion object {
        private const val DAY = 86_400_000L
        /** Later than this after its time, the user is asked first. */
        const val LATE = 10 * 60_000L
        const val UNCONFIRMED = 5 * 60_000L
    }
}
