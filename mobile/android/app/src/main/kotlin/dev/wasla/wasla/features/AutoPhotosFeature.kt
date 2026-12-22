package dev.wasla.wasla.features

import android.content.Context
import android.database.ContentObserver
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.FileAccess
import java.util.concurrent.Executors

/** Off until the user turns it on. Only photos taken after that are sent. */
class AutoPhotosSettings(context: Context) {
    private val prefs = context.getSharedPreferences("auto_photos", Context.MODE_PRIVATE)
    var enabled: Boolean
        get() = prefs.getBoolean("enabled", false)
        set(value) { prefs.edit().putBoolean("enabled", value).remove("last").apply() }
    /** The newest media id already handled, or -1 before the first look. */
    var last: Long
        get() = prefs.getLong("last", -1)
        set(value) { prefs.edit().putLong("last", value).apply() }
}

class AutoPhotosFeature(private val service: ConnectionService) : Feature {
    private val settings = AutoPhotosSettings(service)
    private val handler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    // The camera writes a photo in several steps; wait for it to settle.
    private val scan = Runnable { worker.execute(::sendNew) }
    private val observer = object : ContentObserver(handler) {
        override fun onChange(selfChange: Boolean) = changed()
    }
    init {
        service.contentResolver.registerContentObserver(PhotoStore.collection, true, observer)
        changed()
    }
    fun changed() { handler.removeCallbacks(scan); handler.postDelayed(scan, 3000) }
    override fun ready() = changed()

    private fun sendNew() {
        if (!settings.enabled || !FileAccess(service).allowed || service.saved() == null) return
        try {
            val resolver = service.contentResolver
            if (settings.last < 0) {
                settings.last = PhotoStore.query(resolver, null, null, "_id DESC", 1).firstOrNull()?.id ?: 0
                return
            }
            val fresh = PhotoStore.query(resolver, "${MediaStore.Images.Media._ID} > ? AND ${MediaStore.Images.Media.RELATIVE_PATH} LIKE ?",
                arrayOf(settings.last.toString(), "DCIM/Camera/%"), "_id ASC", 50)
            for (photo in fresh) {
                service.sendFile(photo.path.substringAfterLast('/'), "Wasla Photos") { resolver.openInputStream(photo.uri) ?: error("Gone") }
                settings.last = photo.id
            }
            if (fresh.size == 50) handler.post(::changed)
        } catch (_: Exception) { /* Tried again at the next change or connection. */ }
    }

    override fun close() {
        service.contentResolver.unregisterContentObserver(observer)
        handler.removeCallbacks(scan)
        worker.shutdownNow()
    }
}
