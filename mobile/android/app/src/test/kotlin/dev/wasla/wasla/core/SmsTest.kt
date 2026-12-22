package dev.wasla.wasla.core

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SmsTest {
    @Test fun numbersLoseTypedPunctuation() {
        assertEquals("+201001234567", Sms.number("+20 100-123 (4567)"))
        assertEquals("*100#", Sms.number("*100#"))
        assertNull(Sms.number("Vodafone"))
        assertNull(Sms.number(""))
    }

    @Test fun pageStaysInsideOneFrame() {
        val items = List(40) { JSONObject().put("id", it).put("body", "ا".repeat(Sms.MAX_TEXT)) }
        val reply = Sms.fill(JSONObject().put("type", "sms_messages").put("req", "r"), items, 40)
        assertTrue(reply.toString().toByteArray().size <= 65_536)
        assertTrue(reply.getJSONArray("items").length() in 1..39)
        assertTrue(reply.getBoolean("more"))
    }
}
