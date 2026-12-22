package dev.wasla.wasla

import android.content.Context
import dev.wasla.wasla.core.*
import org.json.JSONArray
import org.json.JSONObject

class PairingStore(context: Context) {
    private val preferences = context.getSharedPreferences("pairing", Context.MODE_PRIVATE)
    fun read(): Pairing? = preferences.getString("peer", null)?.let {
        try {
            val m = JSONObject(it)
            Pairing(m.getString("fp"), (0 until m.getJSONArray("hosts").length()).map { i -> m.getJSONArray("hosts").getString(i) },
                m.getInt("port"), m.getString("id"), m.getString("name"),
                last = if (m.has("lastHost")) Address(m.getString("lastHost"), m.getInt("lastPort")) else null)
        } catch (_: Exception) { null }
    }
    fun write(peer: Pairing) {
        val m = JSONObject().put("fp", peer.fingerprint).put("hosts", JSONArray(peer.hosts)).put("port", peer.port).put("id", peer.id).put("name", peer.name)
        peer.last?.let { m.put("lastHost", it.host).put("lastPort", it.port) }
        check(preferences.edit().putString("peer", m.toString()).commit())
    }
    fun clear() { check(preferences.edit().clear().commit()) }
}
