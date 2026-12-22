package dev.wasla.wasla.core

import org.junit.Assert.*
import org.junit.Test

class ClipboardTest {
    @Test fun onlySendableTextMakesAMessage() {
        assertNull(ClipboardText.message(""))
        assertNull(ClipboardText.message("a".repeat(16_001)))
        assertNull(ClipboardText.message("\u0001".repeat(12_000)))
        assertEquals("مرحبا", ClipboardText.message("مرحبا")!!.getString("text"))
    }
}
