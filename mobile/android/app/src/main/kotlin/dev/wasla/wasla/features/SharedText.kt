package dev.wasla.wasla.features

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.core.ClipboardText
import dev.wasla.wasla.core.LinkMessage

/** Shared text: a link opens on the Mac, anything else goes to its clipboard. Reports what happened. */
fun sendSharedText(text: String, done: (String) -> Unit) {
    val link = LinkMessage.of(text)
    val message = link ?: ClipboardText.message(text) ?: return done("This text is too long to send.")
    val handler = Handler(Looper.getMainLooper())
    val deadline = SystemClock.elapsedRealtime() + 8000
    fun attempt() {
        val service = ConnectionService.instance
        if (service != null && service.connected) {
            service.send(message)
            done(if (link != null) "Link opened on your Mac." else "Text copied to your Mac.")
        } else if (SystemClock.elapsedRealtime() < deadline) handler.postDelayed(::attempt, 100)
        else done("Wasla is not connected to your Mac.")
    }
    attempt()
}
