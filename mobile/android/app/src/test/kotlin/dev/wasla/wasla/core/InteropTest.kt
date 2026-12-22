package dev.wasla.wasla.core

import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.nio.file.Files
import java.security.KeyStore
import javax.net.ssl.KeyManagerFactory

class InteropTest {
    @Test fun pairPingReconnect() {
        val uri = System.getenv("WASLA_INTEROP_URI")
        assumeTrue("WASLA_INTEROP_URI is not set", !uri.isNullOrBlank())
        val peer = Pairing.parse(uri!!)
        val directory = Files.createTempDirectory("wasla-interop").toFile()
        try {
            val keyStoreFile = directory.resolve("client.p12")
            val keytool = java.io.File(System.getProperty("java.home"), "bin/keytool").absolutePath
            val process = ProcessBuilder(keytool, "-genkeypair", "-alias", "wasla", "-keyalg", "EC", "-groupname", "secp256r1", "-sigalg", "SHA256withECDSA",
                "-dname", "CN=Wasla Interop", "-validity", "365", "-storetype", "PKCS12", "-keystore", keyStoreFile.path, "-storepass", "interop-pass", "-keypass", "interop-pass", "-noprompt")
                .redirectErrorStream(true).start()
            val output = process.inputStream.bufferedReader().readText()
            assertEquals(output, 0, process.waitFor())
            val store = KeyStore.getInstance("PKCS12").apply { keyStoreFile.inputStream().use { load(it, "interop-pass".toCharArray()) } }
            val km = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(store, "interop-pass".toCharArray()) }.keyManagers.first()
            val tls = TlsClient(km)
            var liveAddress: Address? = null
            fun connect(code: String?): java.net.Socket {
                var failure: Exception? = null
                for (address in peer.hosts.map { Address(it, peer.port) }) {
                    var socket: java.net.Socket? = null
                    try {
                        socket = tls.connect(address, peer.fingerprint) { }
                        Frames.write(socket.outputStream, Messages.hello("Wasla JVM interop", code))
                        val welcome = Frames.read(socket.inputStream)
                        assertEquals(welcome.toString(), "welcome", welcome.getString("type"))
                        assertEquals(peer.id, welcome.getString("id"))
                        liveAddress = address
                        return socket
                    } catch (e: Exception) { socket?.close(); failure = e }
                    catch (e: AssertionError) { socket?.close(); throw e }
                }
                throw failure ?: IllegalStateException("No addresses")
            }
            connect(peer.code).use { socket ->
                Frames.write(socket.outputStream, Messages.message("ping"))
                while (Frames.read(socket.inputStream).getString("type") != "pong") { /* Offers are replayed after welcome. */ }
            }
            connect(null).use { socket ->
                val transferRoot = directory.resolve("transfers").apply { mkdirs() }
                val id = java.util.UUID.randomUUID().toString()
                val file = transferRoot.resolve("$id.out")
                file.outputStream().use { output ->
                    val random = java.util.Random(); val chunk = ByteArray(65536)
                    repeat(64) { random.nextBytes(chunk); output.write(chunk) }
                }
                val offer = FileOffer(id, "wasla-interop.bin", file.length(), FileOffer.hash(file))
                val expectedReceive = System.getenv("WASLA_INTEROP_RECEIVE_SHA256")
                val receivedHash = java.util.concurrent.atomic.AtomicReference<String>()
                val controlCommands = java.util.concurrent.ConcurrentLinkedQueue<org.json.JSONObject>()
                Transfers(transferRoot, tls, { partial, value, _ ->
                    val hash = FileOffer.hash(partial)
                    object : FilePublication {
                        override val name = value
                        override fun commit() { receivedHash.set(hash) }
                        override fun close() {}
                    }
                }, {}, { controlCommands.add(it) }).use { transfers ->
                    transfers.connected(peer.copy(code = null, last = liveAddress))
                    transfers.enqueue(offer)
                    socket.soTimeout = 1000
                    val reader = FrameReader()
                    val deadline = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(120)
                    var ping = 0L
                    while (System.nanoTime() < deadline) {
                        val now = System.nanoTime()
                        while (true) { val command = controlCommands.poll() ?: break; Frames.write(socket.outputStream, command) }
                        if (now - ping > java.util.concurrent.TimeUnit.SECONDS.toNanos(10)) {
                            Frames.write(socket.outputStream, Messages.message("ping")); ping = now
                        }
                        val message = try { reader.poll(socket.inputStream) } catch (_: java.net.SocketTimeoutException) { null }
                        when (message?.getString("type")) {
                            "ping" -> Frames.write(socket.outputStream, Messages.message("pong"))
                            "file_offer", "file_cancel" -> transfers.message(message)
                        }
                        val outgoing = transfers.snapshot().first { it["id"] == id }
                        if (outgoing["state"] == "failed") fail(outgoing.toString())
                        if (outgoing["state"] == "done" && (expectedReceive == null || transfers.snapshot().any { it["direction"] == "in" && it["state"] == "done" })) break
                    }
                    assertEquals("done", transfers.snapshot().first { it["id"] == id }["state"])
                    if (expectedReceive != null) assertEquals(expectedReceive, receivedHash.get())
                }
            }
        } finally { directory.deleteRecursively() }
    }
}
