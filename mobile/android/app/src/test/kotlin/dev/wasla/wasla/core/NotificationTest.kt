package dev.wasla.wasla.core

import org.junit.Assert.*
import org.junit.Test

class NotificationTest {
    private val item = NotificationItem("k1", "chat", "Chat", "Sara", "hello", 10, true)

    @Test fun postsChangesOnce() {
        val mirror = NotificationMirror()
        assertFalse(mirror.post(item)!!.getBoolean("quiet"))
        assertNull(mirror.post(item))
        assertNotNull(mirror.post(item.copy(text = "again")))
        assertEquals("notif_removed", mirror.removed("k1")!!.getString("type"))
        assertNull(mirror.removed("k1"))
    }

    @Test fun ownMessagesAndAlertOnceUpdatesAreQuiet() {
        val mirror = NotificationMirror()
        assertFalse(mirror.post(item.copy(alertOnce = true))!!.getBoolean("quiet"))
        assertTrue(mirror.post(item.copy(alertOnce = true, text = "50%"))!!.getBoolean("quiet"))
        assertTrue(mirror.post(item.copy(fromSelf = true, text = "You: hi"))!!.getBoolean("quiet"))
    }

    @Test fun syncListsKeysThenReplaysOldestFirst() {
        val mirror = NotificationMirror()
        mirror.post(item.copy(key = "gone"))
        val messages = mirror.sync(listOf(item.copy(key = "new", time = 20), item))
        assertEquals("notif_sync", messages[0].getString("type"))
        assertEquals("[\"new\",\"k1\"]", messages[0].getJSONArray("keys").toString())
        assertEquals(listOf("k1", "new"), messages.drop(1).map { it.getString("key") })
        assertTrue(messages.drop(1).all { it.getBoolean("quiet") })
        assertFalse(mirror.mirrored("gone"))
    }

    @Test fun longValuesFitOneFrame() {
        val message = NotificationMirror().post(item.copy(title = "ع".repeat(1000), text = "😀".repeat(5000)))!!
        assertEquals(200, message.getString("title").length)
        assertEquals(4000, message.getString("text").length)
        assertEquals(199, NotificationMirror.cut("a".repeat(199) + "😀", 200).length)
        val sync = NotificationMirror().sync(List(80) { item.copy(key = "ع".repeat(500) + it) })
        assertTrue(sync[0].toString().toByteArray().size <= 60_000)
    }
}
