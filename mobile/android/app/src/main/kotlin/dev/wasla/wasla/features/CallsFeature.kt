package dev.wasla.wasla.features

import android.Manifest
import android.app.Notification
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioManager
import android.service.notification.StatusBarNotification
import android.telecom.TelecomManager
import android.telephony.TelephonyManager
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.core.Messages
import org.json.JSONObject

/**
 * The phone state says when it rings. The caller's name comes from the dialer's own call
 * notification, so Wasla needs no access to contacts or the call log.
 */
class CallsFeature(private val service: ConnectionService) : Feature {
    private val audio = service.getSystemService(AudioManager::class.java)
    private var ringing = false
    private var active = false
    private var silenced = false
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != TelephonyManager.ACTION_PHONE_STATE_CHANGED) return
            val state = intent.getStringExtra(TelephonyManager.EXTRA_STATE)
            ringing = state == TelephonyManager.EXTRA_STATE_RINGING
            active = state == TelephonyManager.EXTRA_STATE_OFFHOOK
            if (!ringing) unsilence()
            if (!ringing && !active) caller = ""
            report()
        }
    }
    init {
        instance = this
        // A protected system broadcast; it only arrives once READ_PHONE_STATE is granted.
        service.registerReceiver(receiver, IntentFilter(TelephonyManager.ACTION_PHONE_STATE_CHANGED))
    }
    private fun report() { service.send(Messages.message("call_state").put("ringing", ringing).put("active", active).put("caller", caller)) }
    override fun ready() { if (ringing || active) report() }
    fun callerChanged() { if (ringing || active) report() }

    override fun message(message: JSONObject) {
        if (message.getString("type") != "call_cmd") return
        val action = message.optString("action")
        val ok = try {
            when {
                !ringing -> false
                action == "reject" -> reject()
                action == "silence" -> { audio.adjustStreamVolume(AudioManager.STREAM_RING, AudioManager.ADJUST_MUTE, 0); silenced = true; true }
                else -> false
            }
        } catch (_: SecurityException) { false }
        service.send(Messages.message("call_result").put("action", action).put("ok", ok))
    }
    @Suppress("DEPRECATION")
    private fun reject(): Boolean {
        if (service.checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS) != PackageManager.PERMISSION_GRANTED) return false
        return service.getSystemService(TelecomManager::class.java).endCall()
    }
    private fun unsilence() {
        if (!silenced) return
        silenced = false
        try { audio.adjustStreamVolume(AudioManager.STREAM_RING, AudioManager.ADJUST_UNMUTE, 0) } catch (_: SecurityException) { }
    }
    override fun close() { instance = null; unsilence(); service.unregisterReceiver(receiver) }

    companion object {
        private var instance: CallsFeature? = null
        private var caller = ""
        /** Called on the main thread for every posted notification. */
        fun notification(sbn: StatusBarNotification) {
            if (sbn.notification.category != Notification.CATEGORY_CALL) return
            val name = sbn.notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty().take(200)
            if (name.isEmpty() || name == caller) return
            caller = name
            instance?.callerChanged()
        }
    }
}
