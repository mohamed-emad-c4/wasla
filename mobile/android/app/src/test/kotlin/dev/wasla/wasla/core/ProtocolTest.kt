package dev.wasla.wasla.core

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.*
import java.security.cert.CertificateException

class ProtocolTest {
    private val fixtures = JSONObject(javaClass.classLoader!!.getResource("messages.json")!!.readText())
    private fun hex(value: String) = value.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    @Test fun fixtureFrames() {
        val frames = fixtures.getJSONArray("frames")
        for (i in 0 until frames.length()) {
            val f = frames.getJSONObject(i)
            val bytes = hex(f.getString("hex"))
            assertEquals(f.getString("json"), Frames.read(ByteArrayInputStream(bytes)).toString())
            val output = ByteArrayOutputStream()
            Frames.write(output, JSONObject(f.getString("json")))
            assertArrayEquals(bytes, output.toByteArray())
        }
    }
    @Test fun invalidHeaders() {
        val headers = fixtures.getJSONArray("invalidFrameHeaders")
        for (i in 0 until headers.length()) {
            assertThrows(IllegalArgumentException::class.java) { Frames.read(ByteArrayInputStream(hex(headers.getString(i)))) }
        }
    }
    @Test fun fragmentedAndTruncatedFrames() {
        val bytes = hex(fixtures.getJSONArray("frames").getJSONObject(0).getString("hex"))
        val fragmented = object : FilterInputStream(ByteArrayInputStream(bytes)) {
            override fun read(buffer: ByteArray, offset: Int, length: Int) = super.read(buffer, offset, length.coerceAtMost(1))
        }
        assertEquals("ping", Frames.read(fragmented).getString("type"))
        assertThrows(EOFException::class.java) { Frames.read(ByteArrayInputStream(bytes.copyOf(bytes.size - 1))) }
    }
    @Test fun incrementalFramesSurviveReadTimeouts() {
        val bytes = hex(fixtures.getJSONArray("frames").getJSONObject(0).getString("hex"))
        var offset = 0
        var timeout = false
        val stream = object : InputStream() {
            override fun read(): Int = error("Bulk only")
            override fun read(buffer: ByteArray, start: Int, length: Int): Int {
                timeout = !timeout
                if (timeout) throw java.net.SocketTimeoutException()
                if (offset == bytes.size) return -1
                buffer[start] = bytes[offset++]
                return 1
            }
        }
        val reader = FrameReader()
        var message: JSONObject? = null
        repeat(bytes.size * 2) {
            try { reader.poll(stream)?.let { message = it } } catch (_: java.net.SocketTimeoutException) { }
        }
        assertEquals("ping", message!!.getString("type"))
    }
    @Test fun fixtureMessages() {
        val messages = fixtures.getJSONArray("messages")
        for (i in 0 until messages.length()) {
            val m = messages.getJSONObject(i)
            assertEquals(m.getString("type"), Messages.parse(m.toString()).getString("type"))
        }
        assertThrows(Exception::class.java) { Messages.parse("{}") }
        assertThrows(Exception::class.java) { Messages.parse("{\"type\":7}") }
        assertThrows(Exception::class.java) { Messages.parse("{\"type\":\"welcome\",\"v\":2}") }
        assertEquals("future", Messages.parse("{\"type\":\"future\",\"extra\":1}").getString("type"))
    }
    @Test fun fixtureUri() {
        val f = fixtures.getJSONObject("pairingUri")
        val p = Pairing.parse(f.getString("uri"))
        assertEquals(f.getString("fp"), p.fingerprint)
        assertEquals(f.getInt("port"), p.port)
        assertEquals(f.getString("id"), p.id)
        assertEquals(f.getString("name"), p.name)
        assertEquals(f.getString("code"), p.code)
        assertEquals(listOf("192.168.1.10", "10.0.0.5"), p.hosts)
        val invalid = fixtures.getJSONArray("invalidPairingUris")
        for (i in 0 until invalid.length()) assertThrows(Exception::class.java) { Pairing.parse(invalid.getString(i)) }
        assertThrows(Exception::class.java) { Pairing.parse(f.getString("uri") + "&v=1") }
        assertThrows(Exception::class.java) { Pairing.parse(f.getString("uri").replace("192.168.1.10", "999.1.1.1")) }
    }
    @Test fun backoff() {
        val b = Backoff()
        assertEquals(listOf(1000L, 2000L, 4000L, 8000L, 15000L, 15000L), List(6) { b.nextMillis() })
        b.reset(); assertEquals(1000L, b.nextMillis())
    }
    @Test fun pinning() {
        val der = "certificate".toByteArray()
        val pin = Fingerprint.of(der)
        assertEquals(64, pin.length)
        Fingerprint.verify(der, pin)
        assertThrows(CertificateException::class.java) { Fingerprint.verify(der, "0".repeat(64)) }
        assertThrows(CertificateException::class.java) { Fingerprint.verify("other".toByteArray(), pin) }
    }
}
