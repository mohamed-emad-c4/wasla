package dev.wasla.wasla.core

import org.json.JSONObject
import org.json.JSONTokener
import java.io.*
import java.net.URI
import java.net.URLDecoder
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.util.UUID

object Frames {
    fun read(input: InputStream): JSONObject {
        val stream = DataInputStream(input)
        val size = stream.readInt()
        require(size in 1..65536) { "Invalid frame length" }
        val bytes = ByteArray(size)
        stream.readFully(bytes)
        val json = Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(bytes)).toString()
        return Messages.parse(json)
    }
    fun write(output: OutputStream, message: JSONObject) {
        require(message.opt("type") is String)
        val bytes = message.toString().toByteArray(Charsets.UTF_8)
        require(bytes.size in 1..65536)
        DataOutputStream(output).apply { writeInt(bytes.size); write(bytes); flush() }
    }
}

object Messages {
    fun parse(json: String): JSONObject {
        val tokener = JSONTokener(json)
        val m = tokener.nextValue() as? JSONObject ?: error("Expected JSON object")
        require(tokener.nextClean() == '\u0000')
        require(m.get("type") is String)
        when (m.getString("type")) {
            "hello" -> { version(m); require(m.get("name") is String); if (m.has("code")) require(m.get("code") is String) }
            "welcome" -> { version(m); require(m.get("name") is String); UUID.fromString(m.getString("id")) }
            "file_offer" -> FileOffer.parse(m)
            "file_accept", "file_get", "file_data", "file_done", "file_error", "file_cancel" -> {
                val id = m.getString("id"); require(UUID.fromString(id).toString() == id)
                if (m.getString("type") in listOf("file_accept", "file_get", "file_data")) {
                    val offset = m.get("offset"); require(offset is Int || offset is Long)
                    require((offset as Number).toLong() in 0..(1L shl 50))
                }
                if (m.getString("type") == "file_done") require(m.get("name") is String)
                if (m.getString("type") == "file_error") require(m.getString("reason") in listOf("cancelled", "no_space", "hash_mismatch", "not_found", "changed", "io", "busy"))
            }
            "reject" -> require(m.getString("reason") in listOf("not_paired", "bad_code", "bad_version"))
        }
        return m
    }
    private fun version(m: JSONObject) { require(m.get("v") is Int && m.getInt("v") == 1) }
    fun message(type: String) = JSONObject().put("type", type)
    fun hello(name: String, code: String?) = message("hello").put("v", 1).put("name", name).apply {
        if (code != null) put("code", code)
    }
}

data class Address(val host: String, val port: Int)
data class Pairing(val fingerprint: String, val hosts: List<String>, val port: Int,
                   val id: String, val name: String, val code: String? = null,
                   val last: Address? = null) {
    companion object {
        fun parse(value: String): Pairing {
            val uri = URI(value)
            require(uri.scheme == "wasla" && uri.rawAuthority == "pair" && uri.path.isNullOrEmpty() && uri.fragment == null)
            val values = mutableMapOf<String, String>()
            (uri.rawQuery ?: error("Missing query")).split('&').forEach {
                val part = it.split('=', limit = 2)
                require(part.size == 2)
                val key = URLDecoder.decode(part[0], "UTF-8")
                require(!values.containsKey(key))
                values[key] = URLDecoder.decode(part[1], "UTF-8")
            }
            fun field(key: String) = values[key] ?: error("Missing $key")
            require(field("v") == "1")
            val fp = field("fp"); require(fp.matches(Regex("[0-9a-f]{64}")))
            val hosts = field("h").split(','); require(hosts.isNotEmpty())
            hosts.forEach { host ->
                val octets = host.split('.')
                require(octets.size == 4 && octets.all { it.matches(Regex("[0-9]{1,3}")) && it.toInt() in 0..255 })
            }
            require(field("p").matches(Regex("[0-9]{1,5}")))
            val port = field("p").toInt(); require(port in 1..65535)
            val code = field("c"); require(code.matches(Regex("[A-Za-z0-9_-]{22}")))
            val decoded = java.util.Base64.getUrlDecoder().decode(code)
            require(decoded.size == 16 && java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(decoded) == code)
            val id = field("id"); require(UUID.fromString(id).toString() == id.lowercase())
            val name = field("n"); require(name.isNotBlank())
            return Pairing(fp, hosts, port, id, name, code)
        }
    }
}

class Backoff {
    private var attempt = 0
    fun nextMillis(): Long {
        val delay = longArrayOf(1000, 2000, 4000, 8000, 15000)[attempt]
        attempt = (attempt + 1).coerceAtMost(4)
        return delay
    }
    fun reset() { attempt = 0 }
}

/** Incremental decoder: a socket timeout never discards a partial header or body. */
class FrameReader {
    private val header = ByteArray(4)
    private var headerCount = 0
    private var body: ByteArray? = null
    private var bodyCount = 0
    fun poll(input: InputStream): JSONObject? {
        val target = body ?: header
        val count = if (body == null) headerCount else bodyCount
        val n = input.read(target, count, target.size - count)
        if (n < 0) throw EOFException()
        if (body == null) {
            headerCount += n
            if (headerCount == 4) {
                val size = ByteBuffer.wrap(header).int
                require(size in 1..65536) { "Invalid frame length" }
                body = ByteArray(size)
            }
        } else {
            bodyCount += n
            if (bodyCount == target.size) {
                val json = Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(target)).toString()
                body = null; bodyCount = 0; headerCount = 0
                return Messages.parse(json)
            }
        }
        return null
    }
}
