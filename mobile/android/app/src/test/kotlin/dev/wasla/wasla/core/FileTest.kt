package dev.wasla.wasla.core

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.*
import java.net.Socket
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

class FileTest {
    private val fixtures = JSONObject(javaClass.classLoader!!.getResource("messages.json")!!.readText())
    private fun publication(value: String) = object : FilePublication {
        override val name = value
        override fun commit() {}
        override fun close() {}
    }
    private fun offer(file: File) = FileOffer(UUID.randomUUID().toString(), "../hello.txt", file.length(), FileOffer.hash(file))
    private fun frame(type: String, id: String, offset: Long) = Messages.message(type).put("id", id).put("offset", offset)
    private fun bytes(m: JSONObject) = ByteArrayOutputStream().apply { Frames.write(this, m) }.toByteArray()
    @Test fun fixturesAndNames() {
        val names = fixtures.getJSONArray("fileNames")
        for (i in 0 until names.length()) { val row = names.getJSONArray(i); assertEquals(row.getString(1), FileNames.sanitize(row.getString(0))) }
        val messages = fixtures.getJSONArray("fileMessages")
        for (i in 0 until messages.length()) Messages.parse(messages.getJSONObject(i).toString())
        assertEquals("photo (2).jpg", FileNames.unique("photo.jpg") { it in listOf("photo.jpg", "photo (1).jpg") })
        val unicode = FileNames.sanitize("😀".repeat(80) + ".png")
        assertTrue(unicode.toByteArray().size <= 200); assertTrue(unicode.endsWith(".png")); assertFalse(unicode.contains('\uFFFD'))
        assertThrows(Exception::class.java) { Messages.parse(messages.getJSONObject(0).put("size", 1.5).toString()) }
        assertThrows(Exception::class.java) { FileOffer("x", "x", 0, "0".repeat(64)) }
    }
    @Test fun receiveResumeAndHashMismatchNeverPublished() {
        val root = Files.createTempDirectory("wasla-file").toFile()
        try {
            val source = root.resolve("source").apply { writeText("hello world") }; val offer = offer(source)
            val partial = root.resolve("partial").apply { writeText("hello") }
            val input = ByteArrayInputStream(bytes(frame("file_data", offer.id, 5)) + " world".toByteArray())
            val output = ByteArrayOutputStream(); var published = false
            FileData.receive(offer, partial, input, output, { false }, {}) { file, name ->
                assertEquals("hello world", file.readText()); assertEquals("hello.txt", name); published = true; name
            }
            assertTrue(published); assertEquals(5, Frames.read(ByteArrayInputStream(output.toByteArray())).getInt("offset"))
            partial.delete(); published = false
            assertThrows(TransferFailure::class.java) {
                FileData.receive(offer, partial, ByteArrayInputStream(bytes(frame("file_data", offer.id, 0)) + "wrong bytes".toByteArray()), ByteArrayOutputStream(), { false }, {}) { _, name -> published = true; name }
            }
            assertFalse(published); assertFalse(partial.exists())
        } finally { root.deleteRecursively() }
    }
    @Test fun sendResumeAndCancel() {
        val root = Files.createTempDirectory("wasla-file").toFile()
        try {
            val source = root.resolve("source").apply { writeText("hello world") }; val offer = offer(source)
            val input = ByteArrayInputStream(bytes(frame("file_accept", offer.id, 5)) + bytes(Messages.message("file_done").put("id", offer.id).put("name", "hello.txt")))
            val output = ByteArrayOutputStream()
            FileData.send(offer, source, input, output, { false }, {})
            val sent = ByteArrayInputStream(output.toByteArray()); assertEquals("file_offer", Frames.read(sent).getString("type")); assertEquals(" world", sent.readBytes().toString(Charsets.UTF_8))
            assertThrows(TransferFailure::class.java) { FileData.copy(ByteArrayInputStream(ByteArray(200000)), ByteArrayOutputStream(), 200000, 0, { true }, {}) }
        } finally { root.deleteRecursively() }
    }
    /** In-process duplex streams: no network permissions or TLS fixtures required. */
    private class FakeServer : AutoCloseable {
        val localPort = 1234
        var soTimeout = 8000
        val pendingCount get() = pending.size
        private val pending = java.util.concurrent.LinkedBlockingQueue<Socket>()
        private class StreamSocket(val input: InputStream, val output: OutputStream) : Socket() {
            override fun getInputStream() = input
            override fun getOutputStream() = output
            override fun close() { output.close(); input.close() }
        }
        val transport = object : ConnectionClient {
            override fun connect(address: Address, pin: String, own: (Socket) -> Unit): Socket {
                val clientInput = PipedInputStream(65536); val serverInput = PipedInputStream(65536)
                val client = StreamSocket(clientInput, PipedOutputStream(serverInput))
                val server = StreamSocket(serverInput, PipedOutputStream(clientInput))
                own(client); pending.add(server); return client
            }
        }
        fun accept(): Socket = pending.poll(soTimeout.toLong(), TimeUnit.MILLISECONDS) ?: error("Data connection not opened")
        override fun close() { while (true) (pending.poll() ?: break).close() }
    }
    private fun unusedTransport() = object : ConnectionClient {
        override fun connect(address: Address, pin: String, own: (Socket) -> Unit): Socket = error("Offline")
    }
    private fun waitFor(condition: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(8)
        while (!condition() && System.nanoTime() < deadline) Thread.sleep(20)
        assertTrue(condition())
    }
    @Test fun brokenDataConnectionResumesAndCompletionIsPersisted() {
        val root = Files.createTempDirectory("wasla-manager").toFile()
        val payload = ByteArray(3 * 1024 * 1024).also { java.util.Random(17).nextBytes(it) }
        val source = root.resolve("source").apply { writeBytes(payload) }; val offer = offer(source)
        val published = AtomicReference<String>(); val serverFailure = AtomicReference<Throwable>()
        FakeServer().use { server ->
            server.soTimeout = 8000
            val worker = Thread {
                try {
                    server.accept().use { s ->
                        val get = Frames.read(s.inputStream); assertEquals(0, get.getInt("offset"))
                        Frames.write(s.outputStream, frame("file_data", offer.id, 0)); s.outputStream.write(payload, 0, 70000)
                    }
                    server.accept().use { s ->
                        val get = Frames.read(s.inputStream); val offset = get.getInt("offset"); assertEquals(70000, offset)
                        Frames.write(s.outputStream, frame("file_data", offer.id, offset.toLong())); s.outputStream.write(payload, offset, payload.size - offset)
                        assertEquals("file_done", Frames.read(s.inputStream).getString("type"))
                    }
                } catch (e: Throwable) { serverFailure.set(e) }
            }.apply { start() }
            val peer = Pairing("0".repeat(64), listOf("127.0.0.1"), server.localPort, UUID.randomUUID().toString(), "Mac")
            Transfers(root, server.transport, { f, name, _ -> published.set(FileOffer.hash(f)); publication(name) }, {}, {}).use { transfers ->
                transfers.connected(peer); transfers.message(offer.message())
                waitFor { transfers.snapshot().firstOrNull()?.get("state") == "done" }
                assertEquals(offer.sha256, published.get())
                worker.join(8000); serverFailure.get()?.let { throw AssertionError(it) }
            }
            // Lost acknowledgement: re-offer after restart must send done as the FIRST frame.
            Transfers(root, server.transport, { _, _, _ -> error("Must not republish") }, {}, {}).use { transfers ->
                transfers.connected(peer); transfers.message(offer.message())
                server.accept().use { s -> assertEquals("file_done", Frames.read(s.inputStream).getString("type")) }
            }
        }
        root.deleteRecursively()
    }
    @Test fun persistedOutboxCancellationAndUnpairCleanup() {
        val root = Files.createTempDirectory("wasla-outbox").toFile()
        try {
            val id = UUID.randomUUID().toString(); val file = root.resolve("$id.out").apply { writeText("queued") }
            val offer = FileOffer(id, "queued.txt", file.length(), FileOffer.hash(file))
            Transfers(root, unusedTransport(), { _, n, _ -> publication(n) }, {}, {}).use { it.enqueue(offer) }
            Transfers(root, unusedTransport(), { _, n, _ -> publication(n) }, {}, {}).use {
                assertEquals("queued", it.snapshot().single()["state"])
                it.cancel(id); assertEquals("cancelled", it.snapshot().single()["state"]); assertFalse(file.exists())
                it.unpair(); assertTrue(it.snapshot().isEmpty())
            }
        } finally { root.deleteRecursively() }
    }
    @Test fun cancelClosesActiveSocketAndDeletesPartial() {
        val root = Files.createTempDirectory("wasla-cancel").toFile()
        try { FakeServer().use { server ->
            server.soTimeout = 5000
            val offer = FileOffer(UUID.randomUUID().toString(), "file", 100000, "0".repeat(64))
            val peer = Pairing("0".repeat(64), listOf("127.0.0.1"), server.localPort, UUID.randomUUID().toString(), "Mac")
            Transfers(root, server.transport, { _, _, _ -> error("Cancelled transfer published") }, {}, {}).use { t ->
                t.connected(peer); t.message(offer.message())
                server.accept().use { s ->
                    Frames.read(s.inputStream); Frames.write(s.outputStream, frame("file_data", offer.id, 0)); s.outputStream.write(ByteArray(100))
                    waitFor { root.resolve("${offer.id}.part").length() == 100L }
                    t.cancel(offer.id); s.soTimeout = 2000
                    assertEquals(-1, s.inputStream.read()); assertFalse(root.resolve("${offer.id}.part").exists())
                    assertEquals("cancelled", t.snapshot().single()["state"])
                }
            }
        } } finally { root.deleteRecursively() }
    }
    @Test fun blockedDataStreamDoesNotBlockControlPing() {
        val root = Files.createTempDirectory("wasla-heartbeat").toFile()
        try { FakeServer().use { server ->
            val peer = Pairing("0".repeat(64), listOf("127.0.0.1"), server.localPort, UUID.randomUUID().toString(), "Mac")
            val offer = FileOffer(UUID.randomUUID().toString(), "waiting.bin", 200000, "0".repeat(64))
            Transfers(root, server.transport, { _, _, _ -> error("Incomplete file published") }, {}, {}).use { transfers ->
                val host = object : SessionHost {
                    override fun saved() = peer
                    override fun save(pairing: Pairing) {}
                    override fun forget() {}
                    override fun wifi() = true
                    override fun discover(id: String) = emptyList<Address>()
                    override fun status(value: String, error: String?) {}
                    override fun dataPeer(peer: Pairing?) { transfers.connected(peer) }
                    override fun fileMessage(message: JSONObject) { transfers.message(message) }
                }
                Session(host, server.transport, "Phone").use { session ->
                    server.accept().use { control ->
                        assertEquals("hello", Frames.read(control.inputStream).getString("type"))
                        Frames.write(control.outputStream, Messages.message("welcome").put("v", 1).put("id", peer.id).put("name", "Mac"))
                        Frames.write(control.outputStream, offer.message())
                        server.accept().use { data ->
                            assertEquals("file_get", Frames.read(data.inputStream).getString("type"))
                            Frames.write(data.outputStream, frame("file_data", offer.id, 0))
                            data.outputStream.write(ByteArray(100))
                            waitFor { root.resolve("${offer.id}.part").length() == 100L }
                            Frames.write(control.outputStream, Messages.message("ping"))
                            waitFor { control.inputStream.available() > 0 }
                            assertEquals("pong", Frames.read(control.inputStream).getString("type"))
                            transfers.cancel(offer.id)
                        }
                    }
                }
            }
        } } finally { root.deleteRecursively() }
    }
    @Test fun stalePartialsAndLongExtensions() {
        val root = Files.createTempDirectory("wasla-expiry").toFile()
        try {
            val old = root.resolve("${UUID.randomUUID()}.part").apply { writeText("old"); setLastModified(System.currentTimeMillis() - TimeUnit.DAYS.toMillis(8)) }
            val recent = root.resolve("${UUID.randomUUID()}.part").apply { writeText("recent") }
            Transfers(root, unusedTransport(), { _, n, _ -> publication(n) }, {}, {}).use {
                assertFalse(old.exists()); assertTrue(recent.exists())
            }
            val ext = "." + "a".repeat(150)
            assertTrue(FileNames.sanitize("long".repeat(100) + ext).endsWith(ext))
            assertEquals("foo", FileNames.sanitize(" . .foo "))
        } finally { root.deleteRecursively() }
    }

    @Test fun oneFilePerDirectionAndImmediateDone() {
        val root = Files.createTempDirectory("wasla-lanes").toFile()
        try { FakeServer().use { server ->
            val peer = Pairing("0".repeat(64), listOf("127.0.0.1"), server.localPort, UUID.randomUUID().toString(), "Mac")
            Transfers(root, server.transport, { _, n, _ -> publication(n) }, {}, {}).use { t ->
                val offers = (1..2).map {
                    val id = UUID.randomUUID().toString()
                    val file = root.resolve("$id.out").apply { writeBytes(ByteArray(256 * 1024) { it.toByte() }) }
                    FileOffer(id, "out$it.bin", file.length(), FileOffer.hash(file)).also { t.enqueue(it) }
                }
                t.connected(peer)
                server.accept().use { first ->
                    assertEquals(offers[0].id, Frames.read(first.inputStream).getString("id"))
                    Thread.sleep(100); assertEquals(0, server.pendingCount)
                    val incoming = FileOffer(UUID.randomUUID().toString(), "empty", 0, Fingerprint.of(ByteArray(0)))
                    t.message(incoming.message())
                    server.accept().use { data ->
                        assertEquals("file_get", Frames.read(data.inputStream).getString("type"))
                        Frames.write(data.outputStream, frame("file_data", incoming.id, 0))
                        assertEquals("file_done", Frames.read(data.inputStream).getString("type"))
                    }
                    Frames.write(first.outputStream, frame("file_accept", offers[0].id, 0))
                    val bytes = ByteArray(offers[0].size.toInt()); DataInputStream(first.inputStream).readFully(bytes)
                    assertEquals(offers[0].sha256, Fingerprint.of(bytes))
                    Frames.write(first.outputStream, Messages.message("file_done").put("id", offers[0].id).put("name", "out1.bin"))
                }
                server.accept().use { second ->
                    assertEquals(offers[1].id, Frames.read(second.inputStream).getString("id"))
                    Frames.write(second.outputStream, Messages.message("file_done").put("id", offers[1].id).put("name", "already saved.bin"))
                }
                waitFor { t.snapshot().all { it["state"] == "done" } }
                offers.forEach { assertFalse(root.resolve("${it.id}.out").exists()) }
            }
        } } finally { root.deleteRecursively() }
    }

}
