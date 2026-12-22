package dev.wasla.wasla.features

import android.app.Activity
import android.app.PendingIntent
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.service.quicksettings.TileService
import android.widget.Toast
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.core.ClipboardText
import org.json.JSONObject

/** Writing the clipboard from the background is allowed; reading it is not. */
class ClipboardFeature(private val context: Context) : Feature {
    override fun message(message: JSONObject) {
        if (message.getString("type") != "clip_set") return
        val text = message.optString("text")
        if (text.isEmpty()) return
        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Wasla", text))
    }
}

/** Android 10+ only lets the focused app read the clipboard, so this invisible screen takes focus. */
class ClipboardActivity : Activity() {
    private var sent = false
    override fun onCreate(state: Bundle?) { super.onCreate(state) }
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || sent) return
        sent = true
        val clip = getSystemService(ClipboardManager::class.java).primaryClip
        val text = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(this)?.toString().orEmpty()
        val message = ClipboardText.message(text)
        val service = ConnectionService.instance
        val result = when {
            text.isEmpty() -> "The clipboard has no text."
            message == null -> "The copied text is too long to send."
            service == null || !service.connected -> "Wasla is not connected to your Mac."
            else -> { service.send(message); "Clipboard sent to your Mac." }
        }
        Toast.makeText(applicationContext, result, Toast.LENGTH_SHORT).show()
        finish()
    }
}

class ClipboardTile : TileService() {
    @android.annotation.SuppressLint("StartActivityAndCollapseDeprecated")
    override fun onClick() {
        super.onClick()
        val intent = Intent(this, ClipboardActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_MULTIPLE_TASK)
        if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(PendingIntent.getActivity(this, 20, intent, PendingIntent.FLAG_IMMUTABLE))
        else @Suppress("DEPRECATION") startActivityAndCollapse(intent)
    }
}
