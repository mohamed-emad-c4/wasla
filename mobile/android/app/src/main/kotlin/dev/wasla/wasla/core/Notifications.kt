package dev.wasla.wasla.core

import org.json.JSONArray
import org.json.JSONObject

/** One phone notification, already reduced to what the Mac shows. */
data class NotificationItem(
    val key: String, val pkg: String, val app: String, val title: String, val text: String,
    val time: Long, val canReply: Boolean,
    /** The newest line is the user's own message. */
    val fromSelf: Boolean = false,
    val alertOnce: Boolean = false,
    /** Set for chat messages, so that two identical lines in a row are both delivered. */
    val messageTime: Long = 0,
)

/** Turns notification changes into protocol messages. Not thread safe. */
class NotificationMirror {
    private val sent = mutableMapOf<String, List<Any>>()

    fun mirrored(key: String) = key in sent

    fun post(item: NotificationItem): JSONObject? {
        if (item.key.length > MAX_KEY) return null
        val signature = listOf(item.title, item.text, item.canReply, item.messageTime)
        val previous = sent.put(item.key, signature)
        if (previous == signature) return null
        return message(item, quiet = item.fromSelf || (item.alertOnce && previous != null))
    }

    fun removed(key: String): JSONObject? =
        if (sent.remove(key) == null) null else Messages.message("notif_removed").put("key", key)

    /** Everything on the phone, newest first: the key list, then a quiet copy of each. */
    fun sync(items: List<NotificationItem>): List<JSONObject> {
        val kept = items.filter { it.key.length <= MAX_KEY }.sortedByDescending { it.time }.take(MAX_SYNC).toMutableList()
        fun list() = Messages.message("notif_sync").put("keys", JSONArray(kept.map { it.key }))
        while (list().toString().toByteArray().size > 60_000) kept.removeAt(kept.lastIndex)
        sent.clear()
        // Oldest first, so the newest ends up on top on the Mac.
        return listOf(list()) + kept.asReversed().mapNotNull { post(it)?.put("quiet", true) }
    }

    private fun message(item: NotificationItem, quiet: Boolean) = Messages.message("notif_post")
        .put("key", item.key).put("pkg", item.pkg).put("app", cut(item.app, 200))
        .put("title", cut(item.title, 200)).put("text", cut(item.text, 4000))
        .put("time", item.time).put("canReply", item.canReply).put("quiet", quiet)

    companion object {
        const val MAX_KEY = 512
        const val MAX_SYNC = 50
        fun cut(value: String, limit: Int): String {
            if (value.length <= limit) return value
            val end = if (Character.isHighSurrogate(value[limit - 1])) limit - 1 else limit
            return value.substring(0, end)
        }
    }
}
