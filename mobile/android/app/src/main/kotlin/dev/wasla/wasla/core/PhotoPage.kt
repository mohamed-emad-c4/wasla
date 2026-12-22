package dev.wasla.wasla.core

import org.json.JSONObject

/** Which photos a `photos_list` asks for. Paging by the last item, so new photos do not shift the pages. */
class PhotoPage(val limit: Int, val selection: String?, val arguments: Array<String>?) {
    companion object {
        // date_modified, because many files on real phones have no date_added at all and paging would skip them.
        const val ORDER = "date_modified DESC, _id DESC"
        fun of(message: JSONObject): PhotoPage {
            val limit = message.optInt("limit", 60).coerceIn(1, 60)
            if (!message.has("before")) return PhotoPage(limit, null, null)
            // The store keeps seconds; the protocol carries milliseconds.
            val time = (message.getLong("before") / 1000).toString()
            return PhotoPage(limit, "date_modified < ? OR (date_modified = ? AND _id < ?)",
                arrayOf(time, time, message.getLong("beforeId").toString()))
        }
    }
}
