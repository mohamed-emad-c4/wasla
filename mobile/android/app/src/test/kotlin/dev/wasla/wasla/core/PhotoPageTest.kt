package dev.wasla.wasla.core

import org.junit.Assert.*
import org.junit.Test

class PhotoPageTest {
    @Test fun firstPageHasNoCursor() {
        val page = PhotoPage.of(Messages.message("photos_list").put("limit", 500))
        assertEquals(60, page.limit)
        assertNull(page.selection)
    }
    @Test fun laterPagesStartAfterTheLastItem() {
        val page = PhotoPage.of(Messages.message("photos_list").put("limit", 60).put("before", 1_700_000_000_000L).put("beforeId", 42))
        assertEquals("date_modified < ? OR (date_modified = ? AND _id < ?)", page.selection)
        assertArrayEquals(arrayOf("1700000000", "1700000000", "42"), page.arguments)
    }
}
