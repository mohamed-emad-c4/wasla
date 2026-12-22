package dev.wasla.wasla.core

import org.junit.Assert.*
import org.junit.Test
import java.nio.file.Files
import java.util.UUID

class BrowseTest {
    @Test fun pathsAndLinks() {
        val root = Files.createTempDirectory("browse").toFile()
        val outside = Files.createTempDirectory("outside").toFile()
        try {
            val browse = Browse(root)
            listOf("/a", "a/", "a//b", ".", "..", "a/../b", "a\u0000b", "é".repeat(2049)).forEach {
                assertThrows(BrowseFailure::class.java) { browse.resolve(it) }
            }
            Files.createSymbolicLink(root.resolve("escape").toPath(), outside.toPath())
            assertThrows(BrowseFailure::class.java) { browse.resolve("escape") }
            assertEquals(root.canonicalFile, browse.resolve(""))
            assertEquals(0, browse.listing(UUID.randomUUID().toString(), "").single().getJSONArray("entries").length())
        } finally { root.deleteRecursively(); outside.deleteRecursively() }
    }
    @Test fun chunksAndCaps() {
        val root = Files.createTempDirectory("browse").toFile()
        try {
            repeat(5001) { root.resolve("$it-" + "é".repeat(90)).writeText("x") }
            val browse = Browse(root)
            val frames = browse.listing(UUID.randomUUID().toString(), "")
            assertTrue(frames.size > 1)
            assertEquals(5000, frames.sumOf { it.getJSONArray("entries").length() })
            frames.forEachIndexed { i, frame ->
                assertTrue(frame.toString().toByteArray().size <= 65536)
                assertTrue(frame.getBoolean("truncated"))
                assertEquals(i != frames.lastIndex, frame.getBoolean("more"))
            }
            assertThrows(BrowseFailure::class.java) { browse.expand(listOf("")) }
        } finally { root.deleteRecursively() }
    }
    @Test fun expansionKeepsFoldersAndSkipsHiddenFiles() {
        val root = Files.createTempDirectory("expand").toFile()
        try {
            val folder = root.resolve("selected").apply { mkdirs() }
            folder.resolve("nested").mkdir()
            repeat(999) { folder.resolve("f$it").writeText("") }
            folder.resolve("nested/leaf").writeText("")
            folder.resolve(".hidden").writeText("")
            folder.resolve(".wasla-temp").writeText("")
            val files = Browse(root).expand(listOf("selected"))
            assertEquals(1000, files.size)
            assertEquals("selected/nested", files.single { it.path.endsWith("/leaf") }.dir)
            folder.resolve("extra").writeText("")
            assertEquals("too_many", assertThrows(BrowseFailure::class.java) { Browse(root).expand(listOf("selected")) }.reason)
        } finally { root.deleteRecursively() }
    }
    @Test fun uploadNeverOverwritesAndReplays() {
        val root = Files.createTempDirectory("upload").toFile()
        val receipts = Files.createTempDirectory("receipts").toFile()
        try {
            root.resolve("file.txt").writeText("original")
            val partial = receipts.resolve("${UUID.randomUUID()}.part").apply { writeText("verified") }
            val uploads = FolderUploads(receipts, Browse(root), { true }, {})
            uploads.publish(partial, "file.txt", "", { false }).use { it.commit(); assertEquals("file (1).txt", it.name) }
            uploads.publish(partial, "file.txt", "", { false }).use { it.commit(); assertEquals("file (1).txt", it.name) }
            assertEquals("original", root.resolve("file.txt").readText())
            assertEquals("verified", root.resolve("file (1).txt").readText())
            assertEquals(2, root.listFiles()!!.size)
        } finally { root.deleteRecursively(); receipts.deleteRecursively() }
    }
    @Test fun doneAndFailureNeverDeleteSources() {
        val root = Files.createTempDirectory("queue").toFile()
        val phone = Files.createTempDirectory("phone").toFile()
        try {
            val original = phone.resolve("file").apply { writeText("keep") }
            for (fail in listOf(false, true)) {
                val offer = FileOffer(UUID.randomUUID().toString(), "file", original.length(), FileOffer.hash(original), "")
                val reply = java.io.ByteArrayOutputStream().apply {
                    Frames.write(this, Messages.message(if (fail) "file_error" else "file_done").put("id", offer.id).put("reason", "io").put("name", "file"))
                }.toByteArray()
                val tls = object : ConnectionClient {
                    override fun connect(address: Address, pin: String, own: (java.net.Socket) -> Unit): java.net.Socket =
                        object : java.net.Socket() {
                            override fun getInputStream() = java.io.ByteArrayInputStream(reply)
                            override fun getOutputStream() = java.io.ByteArrayOutputStream()
                            override fun setSoTimeout(value: Int) {}
                        }.also(own)
                }
                Transfers(root, tls, { _, _, _ -> error("unused") }, {}, {}).use { t ->
                    t.configureBrowse(Browse(phone), { true }, { _, _, _, _ -> error("unused") })
                    t.enqueueBrowse(offer, "file")
                    t.connected(Pairing("0".repeat(64), listOf("localhost"), 1, UUID.randomUUID().toString(), "Mac"))
                    val deadline = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(3)
                    while (t.snapshot().last()["state"] !in listOf("done", "failed") && System.nanoTime() < deadline) Thread.sleep(10)
                    assertEquals(if (fail) "failed" else "done", t.snapshot().last()["state"])
                    assertEquals("keep", original.readText())
                    t.unpair()
                }
            }
        } finally { root.deleteRecursively(); phone.deleteRecursively() }
    }
    @Test fun originalsSurviveCancellationAndUnpair() {
        val root = Files.createTempDirectory("queue").toFile()
        val phone = Files.createTempDirectory("phone").toFile()
        val original = phone.resolve("original").apply { writeText("keep") }
        val tls = object : ConnectionClient {
            override fun connect(address: Address, pin: String, own: (java.net.Socket) -> Unit): java.net.Socket = error("offline")
        }
        try {
            Transfers(root, tls, { _, _, _ -> error("unused") }, {}, {}).use { transfers ->
                transfers.configureBrowse(Browse(phone), { true }, { _, _, _, _ -> error("unused") })
                val offer = FileOffer(UUID.randomUUID().toString(), original.name, original.length(), FileOffer.hash(original), "")
                transfers.enqueueBrowse(offer, original.name)
                transfers.cancel(offer.id)
                assertEquals("keep", original.readText())
                transfers.enqueueBrowse(offer.copy(id = UUID.randomUUID().toString()), original.name, true)
                transfers.clear(); transfers.unpair()
                assertEquals("keep", original.readText())
            }
        } finally { root.deleteRecursively(); phone.deleteRecursively() }
    }
}
