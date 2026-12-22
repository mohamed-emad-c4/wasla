package dev.wasla.wasla.core

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.security.MessageDigest

class ReplaceTest {
    private val root = Files.createTempDirectory("wasla-replace").toFile()
    private val disk = Disk(root)
    private val note = File(root, "Documents/note.txt").apply { parentFile!!.mkdirs(); writeText("one") }
    private fun sha(text: String) = MessageDigest.getInstance("SHA-256").digest(text.toByteArray()).joinToString("") { "%02x".format(it) }
    private fun save(content: String, base: String, sent: String = content) =
        disk.replace("Documents/note.txt", content.toByteArray().size.toLong(), sha(content), sha(base)) { it.write(sent.toByteArray()) }
    private fun leftovers() = note.parentFile!!.list()!!.filter { it.startsWith(".wasla-") }

    @Test fun savesInPlaceAndKeepsTheOldVersionInTheTrash() {
        assertEquals(Disk.Replaced("Documents/note.txt", false), save("two", "one"))
        assertEquals("two", note.readText())
        assertEquals("one", File(root, "Wasla Trash/Documents/note.txt").readText())
        // The answer was lost and the Mac sends it again: nothing changes.
        assertEquals(Disk.Replaced("Documents/note.txt", false), save("two", "one"))
        assertEquals(listOf("note.txt"), File(root, "Wasla Trash/Documents").list()!!.toList())
        assertTrue(leftovers().isEmpty())
    }

    @Test fun aBrokenTransferLeavesTheFileAlone() {
        assertThrows(IOException::class.java) {
            disk.replace("Documents/note.txt", 3, sha("two"), sha("one")) { it.write('t'.code); throw IOException("connection lost") }
        }
        assertThrows(BrowseFailure::class.java) { save("two", "one", sent = "tw") }
        assertThrows(BrowseFailure::class.java) { save("two", "one", sent = "twx") }
        assertEquals("one", note.readText())
        assertTrue(leftovers().isEmpty())
    }

    @Test fun aFileChangedOnThePhoneIsKeptBesideTheMacVersion() {
        note.writeText("phone")
        val result = save("mac", "one")
        assertEquals(Disk.Replaced("Documents/note (edited on Mac).txt", true), result)
        assertEquals("phone", note.readText())
        assertEquals("mac", File(root, result.path).readText())
        // Sent again, it does not pile up copies.
        assertEquals(result, save("mac", "one"))
        assertEquals(2, note.parentFile!!.list()!!.size)
    }
}
