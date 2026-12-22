package dev.wasla.wasla.features

import android.content.Context
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.NotificationService
import dev.wasla.wasla.core.Messages
import org.json.JSONObject

/** Reading other apps' media sessions uses the notification access Wasla already asks for. */
class MediaFeature(private val service: ConnectionService) : Feature {
    private val handler = Handler(Looper.getMainLooper())
    private val sessions = service.getSystemService(MediaSessionManager::class.java)
    private val audio = service.getSystemService(AudioManager::class.java)
    private var controller: MediaController? = null
    private var listening = false
    private var last = ""
    private val changed = MediaSessionManager.OnActiveSessionsChangedListener { pick(it.orEmpty()) }
    private val callback = object : MediaController.Callback() {
        override fun onPlaybackStateChanged(state: PlaybackState?) = report()
        override fun onMetadataChanged(metadata: MediaMetadata?) = report()
        override fun onSessionDestroyed() = refresh()
    }

    override fun ready() { last = ""; refresh() }

    /** Fails quietly without notification access; tried again on the next welcome or command. */
    private fun refresh() {
        try {
            val component = NotificationService.component(service)
            if (!listening) { sessions.addOnActiveSessionsChangedListener(changed, component, handler); listening = true }
            pick(sessions.getActiveSessions(component))
        } catch (_: SecurityException) { pick(emptyList()) }
    }
    private fun pick(list: List<MediaController>) {
        val next = list.firstOrNull { it.playbackState?.state == PlaybackState.STATE_PLAYING } ?: list.firstOrNull()
        controller?.unregisterCallback(callback)
        controller = next
        next?.registerCallback(callback, handler)
        report()
    }
    private fun report() {
        val c = controller
        val data = c?.metadata
        val app = c?.packageName?.let { pkg ->
            try { service.packageManager.getApplicationLabel(service.packageManager.getApplicationInfo(pkg, 0)).toString() }
            catch (_: Exception) { pkg }
        }.orEmpty()
        val message = Messages.message("media_state").put("available", c != null)
            .put("playing", c?.playbackState?.state == PlaybackState.STATE_PLAYING)
            .put("title", data?.getString(MediaMetadata.METADATA_KEY_TITLE).orEmpty().take(200))
            .put("artist", data?.getString(MediaMetadata.METADATA_KEY_ARTIST).orEmpty().take(200))
            .put("app", app.take(200))
        if (message.toString() == last || !service.connected) return
        last = message.toString()
        service.send(message)
    }

    override fun message(message: JSONObject) {
        if (message.getString("type") != "media_cmd") return
        val controls = controller?.transportControls
        when (message.optString("action")) {
            "play_pause" -> if (controls == null) key(KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE)
                else if (controller?.playbackState?.state == PlaybackState.STATE_PLAYING) controls.pause() else controls.play()
            "next" -> controls?.skipToNext() ?: key(KeyEvent.KEYCODE_MEDIA_NEXT)
            "previous" -> controls?.skipToPrevious() ?: key(KeyEvent.KEYCODE_MEDIA_PREVIOUS)
            "volume_up" -> audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_RAISE, AudioManager.FLAG_SHOW_UI)
            "volume_down" -> audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_LOWER, AudioManager.FLAG_SHOW_UI)
        }
        if (controller == null) refresh()
    }
    private fun key(code: Int) {
        audio.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
        audio.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
    }
    override fun close() {
        controller?.unregisterCallback(callback)
        if (listening) sessions.removeOnActiveSessionsChangedListener(changed)
    }
}
