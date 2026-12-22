package dev.wasla.wasla.core

import org.json.JSONObject

object ClipboardText {
    /** null when the text cannot be sent: empty, too long, or too big for one frame once encoded. */
    fun message(text: String): JSONObject? {
        if (text.isEmpty() || text.length > 16_000) return null
        val message = Messages.message("clip_set").put("text", text)
        return message.takeIf { it.toString().toByteArray(Charsets.UTF_8).size <= 65_536 }
    }
}
