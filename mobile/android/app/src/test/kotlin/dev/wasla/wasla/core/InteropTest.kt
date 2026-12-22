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
                        return socket
                    } catch (e: Exception) { socket?.close(); failure = e }
                    catch (e: AssertionError) { socket?.close(); throw e }
                }
                throw failure ?: IllegalStateException("No addresses")
            }
            connect(peer.code).use { socket ->
                Frames.write(socket.outputStream, Messages.message("ping"))
                assertEquals("pong", Frames.read(socket.inputStream).getString("type"))
            }
            connect(null).use { socket ->
                Frames.write(socket.outputStream, Messages.message("ping"))
                assertEquals("pong", Frames.read(socket.inputStream).getString("type"))
            }
        } finally { directory.deleteRecursively() }
    }
}
