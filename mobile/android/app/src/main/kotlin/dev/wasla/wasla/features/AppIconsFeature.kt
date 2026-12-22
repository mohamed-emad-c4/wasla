package dev.wasla.wasla.features

import dev.wasla.wasla.AppIconPng
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.core.Messages
import java.util.concurrent.Executors

/** Icons for the list of apps on the Mac, drawn only when it asks. */
class AppIconsFeature(private val service: ConnectionService) : Feature {
    private val worker = Executors.newSingleThreadExecutor()

    override fun message(message: org.json.JSONObject) {
        if (message.getString("type") != "app_icons") return
        val names = message.optJSONArray("pkgs") ?: return
        val pkgs = (0 until minOf(names.length(), 20)).map { names.optString(it) }.filter { it.isNotEmpty() && it.length <= 255 }
        worker.execute {
            pkgs.forEach { pkg ->
                service.send(Messages.message("app_icon").put("pkg", pkg).put("icon", AppIconPng.of(service.packageManager, pkg, 112, 64).orEmpty()))
            }
        }
    }

    override fun close() { worker.shutdownNow() }
}
