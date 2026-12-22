package dev.wasla.wasla.core

import org.json.JSONArray
import org.json.JSONObject

object Sms {
    const val MAX_TEXT = 1600
    /** Room left for the envelope inside one 64 KiB frame. */
    private const val BUDGET = 60_000

    /** A number a message can be sent to; spaces and punctuation people type are dropped. */
    fun number(raw: String): String? {
        val kept = raw.filterNot { it in " -()." }
        return kept.takeIf { Regex("\\+?[0-9*#]{2,20}").matches(it) }
    }

    /** Adds `items` in order while the frame still fits, and says whether any were left out. */
    fun fill(reply: JSONObject, items: List<JSONObject>, limit: Int): JSONObject {
        val kept = JSONArray()
        var size = 0
        for (item in items.take(limit)) {
            size += item.toString().toByteArray().size + 1
            if (size > BUDGET) break
            kept.put(item)
        }
        return reply.put("items", kept).put("more", items.size > kept.length())
    }
}
