package dev.wasla.wasla.core

import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import java.nio.file.Files

class DiskTest {
    private val root = Files.createTempDirectory("wasla-disk").toFile()
    private val disk = Disk(root)
    @After fun clean() { root.deleteRecursively() }
    private fun put(path: String, text: String) = disk.write(path, text.length.toLong()) { it.write(text.toByteArray()) }
    private fun fails(block: () -> Unit) = try { block(); fail("expected BrowseFailure") } catch (_: BrowseFailure) { }

    @Test fun deletingMovesToTrashAndKeepsFolders() {
        disk.mkdir("Docs")
        put("Docs/a.txt", "one")
        disk.delete("Docs/a.txt")
        assertFalse(root.resolve("Docs/a.txt").exists())
        assertEquals("one", root.resolve("Wasla Trash/Docs/a.txt").readText())
        disk.delete("Wasla Trash")
        assertFalse(root.resolve("Wasla Trash").exists())
    }

    @Test fun replacingAndRenamingOverKeepTheOldContent() {
        put("a.txt", "old")
        put("a.txt", "newer")
        assertEquals("newer", root.resolve("a.txt").readText())
        assertEquals("old", root.resolve("Wasla Trash/a.txt").readText())
        put("b.txt", "b")
        disk.rename("b.txt", "a.txt")
        assertEquals("b", root.resolve("a.txt").readText())
        assertEquals("newer", root.resolve("Wasla Trash/a (1).txt").readText())
    }

    @Test fun brokenCopyLeavesTheFileAlone() {
        put("a.txt", "old")
        fails { disk.write("a.txt", 10) { it.write("short".toByteArray()) } }
        assertEquals("old", root.resolve("a.txt").readText())
        assertEquals(listOf("a.txt"), root.list()!!.toList())
    }

    @Test fun nothingLeavesSharedStorage() {
        for (path in listOf("../x", "a/../../x", "/etc/passwd", "")) {
            fails { disk.target(path) }
            fails { disk.delete(path) }
        }
    }
}
