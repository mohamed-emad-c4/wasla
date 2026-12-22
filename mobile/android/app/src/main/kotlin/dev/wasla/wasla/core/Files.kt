package dev.wasla.wasla.core

import org.json.JSONObject
import java.io.*
import java.security.MessageDigest
import java.util.UUID

object FileNames {
    private fun cut(s: String, bytes: Int): String {
        val out = StringBuilder(); var used = 0
        s.codePoints().toArray().forEach { cp ->
            val part = String(Character.toChars(cp)); val n = part.toByteArray(Charsets.UTF_8).size
            if (used + n > bytes) return out.toString()
            out.append(part); used += n
        }
        return out.toString()
    }
    fun sanitize(raw: String): String {
        val clean = raw.substringAfterLast('/').substringAfterLast('\\')
            .filter { !Character.isISOControl(it) && it != ':' }.trim().trimStart { it == '.' || it.isWhitespace() }.ifEmpty { "file" }
        val dot = clean.lastIndexOf('.'); val ext = if (dot > 0) cut(clean.substring(dot), 199) else ""
        return cut(if (dot > 0) clean.substring(0, dot) else clean, 200 - ext.toByteArray(Charsets.UTF_8).size).ifEmpty { "f" } + ext
    }
    fun unique(name: String, exists: (String) -> Boolean): String {
        val safe = sanitize(name); var candidate = safe; var n = 1
        val dot = safe.lastIndexOf('.'); val stem = if (dot > 0) safe.substring(0, dot) else safe
        val ext = if (dot > 0) safe.substring(dot) else ""
        while (exists(candidate)) {
            val suffix = " (${n++})"; val ending = cut(ext, 199 - suffix.toByteArray().size)
            candidate = cut(stem, 200 - (suffix + ending).toByteArray().size).ifEmpty { "f" } + suffix + ending
        }
        return candidate
    }
}

data class FileOffer(val id: String, val name: String, val size: Long, val sha256: String, val dir: String? = null) {
    init {
        require(UUID.fromString(id).toString() == id)
        require(size in 0..(1L shl 50)); require(sha256.matches(Regex("[0-9a-f]{64}")))
    }
    fun message() = Messages.message("file_offer").put("id", id).put("name", name).put("size", size).put("sha256", sha256).apply { dir?.let { put("dir", it) } }
    companion object {
        fun parse(m: JSONObject): FileOffer {
            require(m.get("name") is String)
            val size = m.get("size"); require(size is Int || size is Long)
            return FileOffer(m.getString("id"), m.getString("name"), (size as Number).toLong(), m.getString("sha256"), if (m.has("dir")) m.getString("dir") else null)
        }
        fun digest(file: File, cancelled: () -> Boolean = { false }): MessageDigest {
            val digest = MessageDigest.getInstance("SHA-256")
            if (file.exists()) file.inputStream().use { input ->
                val buffer = ByteArray(65536)
                while (true) {
                    if (cancelled()) throw TransferFailure("cancelled")
                    val n = input.read(buffer); if (n < 0) break; digest.update(buffer, 0, n)
                }
            }
            return digest
        }
        fun hex(digest: MessageDigest) = digest.digest().joinToString("") { "%02x".format(it) }
        fun hash(file: File, cancelled: () -> Boolean = { false }) = hex(digest(file, cancelled))
    }
}
class TransferFailure(val reason: String) : IOException(reason)

/** Blocking data protocol, called only by transfer workers. Publication is after full verification. */
object FileData {
    private fun reply(input: InputStream, id: String): JSONObject {
        val m = Frames.read(input); require(m.getString("id") == id)
        if (m.getString("type") == "file_error") throw TransferFailure(m.getString("reason"))
        return m
    }
    private fun offset(m: JSONObject, expected: String, size: Long): Long {
        require(m.getString("type") == expected)
        val v = m.get("offset"); require(v is Int || v is Long)
        return (v as Number).toLong().also { require(it in 0..size) }
    }
    fun send(offer: FileOffer, file: File, input: InputStream, output: OutputStream, cancelled: () -> Boolean, progress: (Long) -> Unit, checkSource: Boolean = true, openSource: (() -> File)? = null): String {
        if (!file.isFile || file.length() != offer.size || checkSource && FileOffer.hash(file, cancelled) != offer.sha256) throw TransferFailure("changed")
        Frames.write(output, offer.message())
        val accept = reply(input, offer.id)
        if (accept.getString("type") == "file_done") return accept.getString("name")
        val start = offset(accept, "file_accept", offer.size)
        FileInputStream(openSource?.invoke() ?: file).use { source -> source.channel.position(start); copy(source, output, offer.size - start, start, cancelled, progress) }
        output.flush()
        val done = reply(input, offer.id); require(done.getString("type") == "file_done")
        return done.getString("name")
    }
    fun receive(offer: FileOffer, partial: File, input: InputStream, output: OutputStream, cancelled: () -> Boolean,
                progress: (Long) -> Unit, prefixDigest: MessageDigest = FileOffer.digest(partial, cancelled), available: () -> Boolean = { true }, publish: (File, String) -> String): String {
        val start = partial.length(); require(start <= offer.size)
        Frames.write(output, Messages.message("file_get").put("id", offer.id).put("offset", start))
        val data = reply(input, offer.id); require(offset(data, "file_data", offer.size) == start)
        if (!available()) {
            Frames.write(output, Messages.message("file_error").put("id", offer.id).put("reason", "no_space"))
            throw TransferFailure("no_space")
        }
        FileOutputStream(partial, true).use { target -> copy(input, target, offer.size - start, start, cancelled, progress) { bytes, n -> prefixDigest.update(bytes, 0, n) } }
        if (cancelled()) throw TransferFailure("cancelled")
        if (partial.length() != offer.size || FileOffer.hex(prefixDigest) != offer.sha256) {
            partial.delete(); Frames.write(output, Messages.message("file_error").put("id", offer.id).put("reason", "hash_mismatch")); throw TransferFailure("hash_mismatch")
        }
        if (cancelled()) throw TransferFailure("cancelled")
        val name = publish(partial, FileNames.sanitize(offer.name))
        // The caller persists completion BEFORE acknowledging, so a lost ack is idempotent.
        return name
    }
    fun copy(input: InputStream, output: OutputStream, count: Long, start: Long, cancelled: () -> Boolean, progress: (Long) -> Unit, consume: (ByteArray, Int) -> Unit = { _, _ -> }) {
        var done = 0L; val buffer = ByteArray(65536); progress(start)
        while (done < count) {
            if (cancelled()) throw TransferFailure("cancelled")
            val n = input.read(buffer, 0, minOf(buffer.size.toLong(), count - done).toInt())
            if (n < 0) throw EOFException()
            if (n == 0) continue
            output.write(buffer, 0, n); consume(buffer, n); done += n; progress(start + done)
        }
    }
}
