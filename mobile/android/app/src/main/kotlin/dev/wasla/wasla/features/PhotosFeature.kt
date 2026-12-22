package dev.wasla.wasla.features

import android.content.ContentResolver
import android.content.ContentUris
import android.graphics.Bitmap
import android.net.Uri
import android.os.Bundle
import android.provider.MediaStore
import android.util.Base64
import android.util.Size
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.FileAccess
import dev.wasla.wasla.core.Messages
import dev.wasla.wasla.core.PhotoPage
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

data class Photo(val id: Long, val path: String, val size: Long, val time: Long) {
    val uri: Uri get() = ContentUris.withAppendedId(PhotoStore.collection, id)
}

object PhotoStore {
    val collection: Uri get() = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)

    fun query(resolver: ContentResolver, selection: String?, args: Array<String>?, order: String, limit: Int): List<Photo> {
        val query = Bundle().apply {
            putString(ContentResolver.QUERY_ARG_SQL_SELECTION, selection)
            putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args)
            putString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER, order)
            putInt(ContentResolver.QUERY_ARG_LIMIT, limit)
        }
        val columns = arrayOf(MediaStore.Images.Media._ID, MediaStore.Images.Media.RELATIVE_PATH,
            MediaStore.Images.Media.DISPLAY_NAME, MediaStore.Images.Media.SIZE, MediaStore.Images.Media.DATE_MODIFIED)
        val result = mutableListOf<Photo>()
        resolver.query(collection, columns, query, null)?.use { c ->
            while (c.moveToNext()) {
                val name = c.getString(2) ?: continue
                result.add(Photo(c.getLong(0), c.getString(1).orEmpty() + name, c.getLong(3), c.getLong(4) * 1000))
            }
        }
        return result
    }
}

/** The gallery on the Mac. Downloads reuse file browsing, so the same switch and access gate apply. */
class PhotosFeature(private val service: ConnectionService) : Feature {
    private val worker = Executors.newSingleThreadExecutor()

    override fun message(message: JSONObject) {
        val type = message.getString("type")
        if (type != "photos_list" && type != "photo_thumb") return
        val req = message.optString("req")
        worker.execute {
            val gate = FileAccess(service).reason()
            if (type == "photos_list") {
                val reply = Messages.message("photos").put("req", req)
                if (gate != null) reply.put("reason", gate)
                else try {
                    val page = PhotoPage.of(message)
                    // One extra row tells whether there is another page.
                    val found = PhotoStore.query(service.contentResolver, page.selection, page.arguments, PhotoPage.ORDER, page.limit + 1)
                    val items = JSONArray()
                    found.take(page.limit).forEach { items.put(JSONObject().put("id", it.id).put("path", it.path).put("size", it.size).put("time", it.time)) }
                    reply.put("items", items).put("more", found.size > page.limit)
                    if (reply.toString().toByteArray().size > 65_536) { reply.remove("items"); reply.put("reason", "io") }
                } catch (_: Exception) { reply.put("reason", "io") }
                service.send(reply)
            } else if (gate == null) {
                val id = message.optLong("id")
                service.send(Messages.message("photo_thumbnail").put("req", req).put("id", id).put("data", thumbnail(id)))
            }
        }
    }

    private fun thumbnail(id: Long): String = try {
        val bitmap = service.contentResolver.loadThumbnail(ContentUris.withAppendedId(PhotoStore.collection, id), Size(256, 256), null)
        sequenceOf(75, 40).map { quality ->
            val bytes = ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, quality, it) }.toByteArray()
            Base64.encodeToString(bytes, Base64.NO_WRAP)
        }.firstOrNull { it.length <= 48_000 }.orEmpty()
    } catch (_: Exception) { "" }

    override fun close() { worker.shutdownNow() }
}
