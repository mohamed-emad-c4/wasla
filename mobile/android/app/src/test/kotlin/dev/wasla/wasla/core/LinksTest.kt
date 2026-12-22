package dev.wasla.wasla.core

import org.junit.Assert.*
import org.junit.Test

class LinksTest {
    @Test fun findsOnlyWebLinks() {
        assertEquals("https://example.com/a?b=1", Links.find("Look at this: https://example.com/a?b=1."))
        assertNull(Links.find("file:///etc/passwd"))
        assertNull(Links.find("just words"))
        assertFalse(Links.isWeb("javascript:alert(1)"))
    }
}
