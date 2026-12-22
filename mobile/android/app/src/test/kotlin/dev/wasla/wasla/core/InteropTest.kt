package dev.wasla.wasla.core

import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.nio.file.Files
import java.security.KeyStore
import javax.net.ssl.KeyManagerFactory

class InteropTest {
    /** A phone with more photos than two pages, answering the Mac's gallery walk. Run with `--photos`. */
    @Test fun galleryPages() {
        val uri = System.getenv("WASLA_INTEROP_GALLERY_URI")
        assumeTrue("WASLA_INTEROP_GALLERY_URI is not set", !uri.isNullOrBlank())
        val peer = Pairing.parse(uri!!)
        val directory = Files.createTempDirectory("wasla-gallery").toFile()
        try {
            val tls = TlsClient(testKeys(directory))
            val socket = tls.connect(Address(peer.hosts.first(), peer.port), peer.fingerprint) { }
            socket.use {
                Frames.write(socket.outputStream, Messages.hello("Wasla JVM gallery", peer.code))
                assertEquals("welcome", Frames.read(socket.inputStream).getString("type"))
                Frames.write(socket.outputStream, Messages.message("status").put("battery", 50).put("charging", false))
                // 150 photos, several sharing a second so that paging has to use the id as well.
                val photos = (150 downTo 1).map { id -> id.toLong() to (1_700_000_000L + id / 7) * 1000 }
                val data = java.util.Base64.getEncoder().encodeToString(ByteArray(36_000).also { java.util.Random(1).nextBytes(it) })
                var thumbnails = 0
                socket.soTimeout = 30000
                while (thumbnails < photos.size) {
                    val m = Frames.read(socket.inputStream)
                    when (m.getString("type")) {
                        "photos_list" -> {
                            val page = PhotoPage.of(m)
                            val older = page.arguments?.let { a -> photos.filter { (id, time) ->
                                time / 1000 < a[0].toLong() || (time / 1000 == a[1].toLong() && id < a[2].toLong()) } } ?: photos
                            val items = org.json.JSONArray()
                            older.take(page.limit).forEach { (id, time) -> items.put(org.json.JSONObject().put("id", id).put("path", "DCIM/$id.jpg").put("size", 1).put("time", time)) }
                            Frames.write(socket.outputStream, Messages.message("photos").put("req", m.getString("req")).put("items", items).put("more", older.size > page.limit))
                        }
                        "photo_thumb" -> {
                            Frames.write(socket.outputStream, Messages.message("photo_thumbnail").put("req", m.getString("req")).put("id", m.getLong("id")).put("data", data))
                            thumbnails++
                        }
                        "ping" -> Frames.write(socket.outputStream, Messages.message("pong"))
                    }
                }
                Frames.write(socket.outputStream, Messages.message("ping"))
                while (Frames.read(socket.inputStream).getString("type") != "pong") { }
                // Let the Mac read everything before the socket closes.
                Thread.sleep(2000)
            }
        } finally { directory.deleteRecursively() }
    }

    private fun testKeys(directory: java.io.File): javax.net.ssl.KeyManager {
        val file = directory.resolve("client.p12")
        val keytool = java.io.File(System.getProperty("java.home"), "bin/keytool").absolutePath
        val process = ProcessBuilder(keytool, "-genkeypair", "-alias", "wasla", "-keyalg", "EC", "-groupname", "secp256r1", "-sigalg", "SHA256withECDSA",
            "-dname", "CN=Wasla Interop", "-validity", "365", "-storetype", "PKCS12", "-keystore", file.path, "-storepass", "interop-pass", "-keypass", "interop-pass", "-noprompt")
            .redirectErrorStream(true).start()
        val output = process.inputStream.bufferedReader().readText()
        assertEquals(output, 0, process.waitFor())
        val store = KeyStore.getInstance("PKCS12").apply { file.inputStream().use { load(it, "interop-pass".toCharArray()) } }
        return KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(store, "interop-pass".toCharArray()) }.keyManagers.first()
    }

    /** A phone serving Finder's requests from a temporary folder until the stop file appears. Run with `--webdav`. */
    @Test fun disk() {
        val uri = System.getenv("WASLA_INTEROP_DISK_URI")
        assumeTrue("WASLA_INTEROP_DISK_URI is not set", !uri.isNullOrBlank())
        val root = java.io.File(System.getenv("WASLA_INTEROP_DISK_ROOT")!!)
        val stop = java.io.File(System.getenv("WASLA_INTEROP_DISK_STOP")!!)
        val peer = Pairing.parse(uri!!)
        val directory = Files.createTempDirectory("wasla-disk-phone").toFile()
        val workers = java.util.concurrent.Executors.newCachedThreadPool()
        try {
            val tls = TlsClient(testKeys(directory))
            val address = Address(peer.hosts.first(), peer.port)
            tls.connect(address, peer.fingerprint) { }.use { socket ->
                val output = socket.getOutputStream()
                fun send(message: org.json.JSONObject) = synchronized(output) { Frames.write(output, message) }
                send(Messages.hello("Wasla JVM disk", peer.code))
                assertEquals("welcome", Frames.read(socket.inputStream).getString("type"))
                send(Messages.message("status").put("battery", 50).put("charging", false))
                socket.soTimeout = 1000
                val reader = FrameReader()
                var ping = System.nanoTime()
                while (!stop.exists()) {
                    if ((System.nanoTime() - ping) / 1_000_000 > 5000) { send(Messages.message("ping")); ping = System.nanoTime() }
                    val m = try { reader.poll(socket.inputStream) } catch (_: java.net.SocketTimeoutException) { null } ?: continue
                    when (m.getString("type")) {
                        "ping" -> send(Messages.message("pong"))
                        "fs_list" -> workers.execute {
                            try { Browse(root).listing(m.getString("req"), m.getString("path")).forEach { send(it) } }
                            catch (e: BrowseFailure) { send(Messages.message("fs_error").put("req", m.getString("req")).put("reason", e.reason)) }
                        }
                        in DiskRequest.types -> workers.execute {
                            DiskRequest.run(m, Disk(root), { tls.connect(address, peer.fingerprint) { } }, ::send)
                        }
                    }
                }
            }
        } finally { workers.shutdownNow(); directory.deleteRecursively() }
    }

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
                // A feature message with a numeric id once made the Mac drop the connection.
                listOf(
                    Messages.message("status").put("battery", 50).put("charging", false),
                    Messages.message("media_state").put("available", true).put("playing", true).put("title", "t").put("artist", "a").put("app", "p"),
                    Messages.message("call_state").put("ringing", false).put("active", false).put("caller", ""),
                    Messages.message("ring_state").put("ringing", false),
                    Messages.message("photos").put("req", "r").put("items", org.json.JSONArray()),
                ).forEach { Frames.write(socket.outputStream, it) }
                // As many full-size thumbnails as the gallery asks for.
                val data = java.util.Base64.getEncoder().encodeToString(ByteArray(36_000).also { java.util.Random(1).nextBytes(it) })
                repeat(60) { Frames.write(socket.outputStream, Messages.message("photo_thumbnail").put("req", "r").put("id", 1000000123L + it).put("data", data)) }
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

    /** The phone side of browsing against wasla-devserver run with --list "", --get selected and --send-to inbox FILE. */
    @Test fun browse() {
        val uri = System.getenv("WASLA_BROWSE_URI")
        assumeTrue("WASLA_BROWSE_URI is not set", !uri.isNullOrBlank())
        val peer = Pairing.parse(uri!!)
        val phone = java.io.File(System.getenv("WASLA_BROWSE_ROOT")!!)
        val directory = Files.createTempDirectory("wasla-browse").toFile()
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
            val address = Address(peer.hosts.first(), peer.port)
            val browse = Browse(phone)
            val root = directory.resolve("transfers").apply { mkdirs() }
            val commands = java.util.concurrent.ConcurrentLinkedQueue<org.json.JSONObject>()
            tls.connect(address, peer.fingerprint) { }.use { socket ->
                Frames.write(socket.outputStream, Messages.hello("Wasla JVM browse", peer.code))
                assertEquals("welcome", Frames.read(socket.inputStream).getString("type"))
                Transfers(root, tls, { _, _, _ -> error("Downloads is not used here") }, {}, { commands.add(it) }).use { transfers ->
                    transfers.configureBrowse(browse, { true }) { file, name, dir, cancelled ->
                        FolderUploads(root, browse, { true }, {}).publish(file, name, dir, cancelled)
                    }
                    transfers.connected(peer.copy(code = null, last = address))
                    socket.soTimeout = 500
                    val reader = FrameReader()
                    val deadline = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(60)
                    var ping = 0L
                    var settled = 0L
                    while (System.nanoTime() < deadline) {
                        while (true) { Frames.write(socket.outputStream, commands.poll() ?: break) }
                        if (System.nanoTime() - ping > 5_000_000_000) { Frames.write(socket.outputStream, Messages.message("ping")); ping = System.nanoTime() }
                        val m = try { reader.poll(socket.inputStream) } catch (_: java.net.SocketTimeoutException) { null }
                        when (m?.getString("type")) {
                            "ping" -> Frames.write(socket.outputStream, Messages.message("pong"))
                            "fs_list" -> browse.listing(m.getString("req"), m.getString("path")).forEach { Frames.write(socket.outputStream, it) }
                            "fs_get" -> {
                                val paths = m.getJSONArray("paths")
                                val sources = browse.expand((0 until paths.length()).map { paths.getString(it) })
                                Frames.write(socket.outputStream, Messages.message("fs_queued").put("req", m.getString("req")).put("count", sources.size))
                                sources.forEach { source ->
                                    val file = browse.resolve(source.path)
                                    transfers.enqueueBrowse(FileOffer(java.util.UUID.randomUUID().toString(), file.name, file.length(), FileOffer.hash(file), source.dir), source.path)
                                }
                            }
                            "file_offer", "file_cancel" -> transfers.message(m)
                        }
                        val all = transfers.snapshot()
                        assertTrue(all.toString(), all.none { it["state"] == "failed" })
                        // Two downloads and one upload, then a moment for the Mac to read the last reply.
                        if (all.size == 3 && all.all { it["state"] == "done" }) {
                            if (settled == 0L) settled = System.nanoTime()
                            if (System.nanoTime() - settled > 2_000_000_000) break
                        }
                    }
                    assertEquals(transfers.snapshot().toString(), 3, transfers.snapshot().count { it["state"] == "done" })
                }
            }
        } finally { directory.deleteRecursively() }
    }
}
