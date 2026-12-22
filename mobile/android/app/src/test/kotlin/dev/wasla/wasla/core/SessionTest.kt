package dev.wasla.wasla.core

import org.junit.Assert.*
import org.junit.Test
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class SessionTest {
    private val original = Pairing("0".repeat(64), listOf("127.0.0.1"), 1234,
        "8c3f1c0e-2f0a-4b8e-9d5a-1b2c3d4e5f60", "Old Mac")
    private class Host(@Volatile var peer: Pairing?) : SessionHost {
        @Volatile var online = true
        val connected = CountDownLatch(1)
        val rejected = CountDownLatch(1)
        val forgotten = CountDownLatch(1)
        @Volatile var latest = ""
        override fun saved() = peer
        override fun save(pairing: Pairing) { peer = pairing }
        override fun forget() { peer = null; forgotten.countDown() }
        override fun wifi() = online
        override fun discover(id: String) = emptyList<Address>()
        override fun status(value: String, error: String?) {
            latest = value
            if (value == "Connected") connected.countDown()
            if (error != null || value == "Needs pairing again") rejected.countDown()
        }
    }
    private fun transport(port: Int) = object : ConnectionClient {
        override fun connect(address: Address, pin: String, own: (Socket) -> Unit): Socket {
            val socket = Socket()
            own(socket)
            socket.connect(java.net.InetSocketAddress("127.0.0.1", port), 1000)
            socket.soTimeout = 2000
            return socket
        }
    }
    @Test fun failedPairingPreservesExistingPeer() {
        ServerSocket(0).use { server ->
            val host = Host(original)
            val session = Session(host, transport(server.localPort), "Phone")
            try {
                session.pair(original.copy(name = "New Mac", code = "AAECAwQFBgcICQoLDA0ODw"))
                // The service can begin reconnecting the old peer before the scan command.
                var receivedPairing = false
                while (!receivedPairing) {
                    server.soTimeout = 3000
                    server.accept().use { socket ->
                        socket.soTimeout = 2000
                        val hello = try { Frames.read(socket.inputStream) } catch (_: Exception) { null }
                        if (hello?.has("code") == true) {
                            receivedPairing = true
                            Frames.write(socket.outputStream, Messages.message("reject").put("reason", "bad_code"))
                        }
                    }
                }
                assertTrue(host.rejected.await(3, TimeUnit.SECONDS))
                assertEquals(original, host.saved())
            } finally { session.close() }
        }
    }
    @Test fun welcomeCommitsThenConnectedUnpairForgetsAndSends() {
        ServerSocket(0).use { server ->
            val host = Host(null)
            val session = Session(host, transport(server.localPort), "Phone")
            try {
                session.pair(original.copy(code = "AAECAwQFBgcICQoLDA0ODw"))
                server.soTimeout = 3000
                server.accept().use { socket ->
                    socket.soTimeout = 3000
                    assertTrue(Frames.read(socket.inputStream).has("code"))
                    assertNull(host.saved())
                    Frames.write(socket.outputStream, Messages.message("welcome").put("v", 1).put("id", original.id).put("name", "My Mac"))
                    assertTrue(host.connected.await(3, TimeUnit.SECONDS))
                    assertNull(host.saved()!!.code)
                    assertEquals("My Mac", host.saved()!!.name)
                    Frames.write(socket.outputStream, Messages.message("ping"))
                    assertEquals("pong", Frames.read(socket.inputStream).getString("type"))
                    session.unpair()
                    assertEquals("unpair", Frames.read(socket.inputStream).getString("type"))
                    assertTrue(host.forgotten.await(3, TimeUnit.SECONDS))
                    assertNull(host.saved())
                }
            } finally { session.close() }
        }
    }
    @Test fun unpairWhileOffline() {
        val host = Host(original).apply { online = false }
        val session = Session(host, transport(1), "Phone")
        try {
            session.unpair()
            assertTrue(host.forgotten.await(1, TimeUnit.SECONDS))
            assertNull(host.saved())
        } finally { session.close() }
    }
    @Test fun notPairedStopsUntilAnotherScan() {
        ServerSocket(0).use { server ->
            val host = Host(original)
            val session = Session(host, transport(server.localPort), "Phone")
            try {
                server.soTimeout = 3000
                server.accept().use { socket ->
                    socket.soTimeout = 2000
                    assertFalse(Frames.read(socket.inputStream).has("code"))
                    Frames.write(socket.outputStream, Messages.message("reject").put("reason", "not_paired"))
                }
                assertTrue(host.rejected.await(3, TimeUnit.SECONDS))
                session.networkChanged()
                server.soTimeout = 1200
                assertThrows(java.net.SocketTimeoutException::class.java) { server.accept().close() }
                assertEquals("Needs pairing again", host.latest)
            } finally { session.close() }
        }
    }
}
