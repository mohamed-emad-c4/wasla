package dev.wasla.wasla.features

import android.app.*
import android.content.*
import android.media.*
import android.os.*
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.core.Messages
import org.json.JSONObject

class PhoneStatus(private val service: ConnectionService) : Feature {
    private var last: Pair<Int, Boolean>? = null
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) { report(intent) }
    }
    init { service.registerReceiver(receiver, IntentFilter(Intent.ACTION_BATTERY_CHANGED)) }
    private fun report(intent: Intent, force: Boolean = false) {
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        if (level < 0 || scale <= 0) return
        val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
        val value = (level * 100 / scale).coerceIn(0, 100) to (status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL)
        if (force || value != last) { last = value; service.send(Messages.message("status").put("battery", value.first).put("charging", value.second)) }
    }
    override fun ready() { service.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))?.let { report(it, true) } }
    override fun close() { service.unregisterReceiver(receiver) }
}

class FindPhone(private val service: ConnectionService) : Feature {
    private val handler = Handler(Looper.getMainLooper())
    private val audio = service.getSystemService(AudioManager::class.java)
    private val notifications = service.getSystemService(NotificationManager::class.java)
    private var player: MediaPlayer? = null
    private var oldVolume: Int? = null
    private val timeout = Runnable { stop() }
    init { notifications.createNotificationChannel(NotificationChannel("ring", "Find phone", NotificationManager.IMPORTANCE_HIGH)) }
    override fun ready() { state() }
    override fun message(message: JSONObject) { when (message.optString("type")) { "ring_start" -> start(); "ring_stop" -> stop() } }
    private fun state() { service.send(Messages.message("ring_state").put("ringing", player != null)) }
    private fun start() {
        if (player != null) { state(); return }
        try {
            oldVolume = audio.getStreamVolume(AudioManager.STREAM_ALARM)
            audio.setStreamVolume(AudioManager.STREAM_ALARM, audio.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
            val p = MediaPlayer(); player = p
            p.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
            p.setDataSource(service, android.provider.Settings.System.DEFAULT_ALARM_ALERT_URI)
            p.isLooping = true; p.prepare(); p.start()
            val intent = Intent(service, ConnectionService::class.java).setAction("dev.wasla.wasla.STOP_RING")
            val pending = PendingIntent.getService(service, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val notification = Notification.Builder(service, "ring").setSmallIcon(android.R.drawable.ic_lock_idle_alarm).setContentTitle("Phone is ringing").setOngoing(true).addAction(Notification.Action.Builder(null, "Stop", pending).build()).build()
            notifications.notify(42, notification)
            handler.postDelayed(timeout, 60000); state()
        } catch (_: Exception) { stop() }
    }
    fun stop() {
        handler.removeCallbacks(timeout)
        player?.let { try { it.stop() } catch (_: Exception) {} ; it.release() }; player = null
        oldVolume?.let { audio.setStreamVolume(AudioManager.STREAM_ALARM, it, 0) }; oldVolume = null
        notifications.cancel(42); state()
    }
    override fun close() { stop() }
}
