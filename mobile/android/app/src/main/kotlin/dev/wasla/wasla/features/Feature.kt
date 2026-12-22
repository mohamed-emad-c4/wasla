package dev.wasla.wasla.features

import org.json.JSONObject

/** One phone-side feature. ConnectionService calls all of these on the main thread. */
interface Feature {
    fun message(message: JSONObject) {}
    /** After every welcome. */
    fun ready() {}
    fun disconnected() {}
    fun close() {}
}
