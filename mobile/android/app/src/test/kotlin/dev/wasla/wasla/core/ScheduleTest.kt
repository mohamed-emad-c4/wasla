package dev.wasla.wasla.core

import org.junit.Assert.*
import org.junit.Test
import java.nio.file.Files

class ScheduleTest {
    private val now = 1_800_000_000_000L
    private val minute = 60_000L
    private fun file() = Files.createTempDirectory("wasla-sched").toFile().resolve("scheduled.json")

    @Test fun aMessageIsSentOnceAndOnlyWhenDue() {
        val file = file()
        val schedule = Schedule(file)
        assertNull(schedule.add("a", "+20 100", "Sara", "Hi", now + minute, now))
        assertNull("the same request twice", schedule.add("a", "+20 100", "Sara", "Hi", now + minute, now))
        assertEquals(1, schedule.list().size)
        assertTrue(schedule.due(now).isEmpty())
        assertEquals(listOf("a"), schedule.due(now + minute).map { it.id })
        assertTrue(schedule.due(now + minute).isEmpty())
        // A restart between handing it to the radio and the answer must not send it again.
        val restarted = Schedule(file)
        assertEquals("sending", restarted.get("a")!!.state)
        assertTrue(restarted.due(now + 2 * minute).isEmpty())
        assertNull(restarted.sendMissed("a", now + 2 * minute))
        assertTrue(restarted.recover(now + 10 * minute))
        assertEquals("unconfirmed", restarted.get("a")!!.reason)
        assertTrue(restarted.due(now + 11 * minute).isEmpty())
    }

    @Test fun aLateMessageWaitsForTheUser() {
        val schedule = Schedule(file())
        schedule.add("late", "100", "", "x", now + minute, now)
        schedule.add("soon", "100", "", "y", now + minute, now)
        schedule.remove("soon")
        assertTrue(schedule.due(now + minute + Schedule.LATE + 1).isEmpty())
        assertEquals("missed", schedule.get("late")!!.state)
        assertEquals("late", schedule.sendMissed("late", now + 30 * minute)!!.id)
        assertNull(schedule.sendMissed("late", now + 30 * minute))
    }

    @Test fun allPartsMustBeConfirmedAndSendingCannotBeCancelled() {
        val schedule = Schedule(file())
        schedule.add("a", "100", "", "long", now + minute, now)
        schedule.due(now + minute)
        schedule.started("a", 2)
        assertFalse(schedule.remove("a"))
        assertFalse(schedule.confirmed("a", now + minute))
        assertTrue(schedule.confirmed("a", now + minute))
        assertEquals("sent", schedule.get("a")!!.state)
        assertTrue(schedule.remove("a"))
    }

    @Test fun badRequestsAreRefused() {
        val schedule = Schedule(file())
        assertEquals("invalid", schedule.add("a", "not a number", "", "x", now + minute, now))
        assertEquals("invalid", schedule.add("a", "100", "", "", now + minute, now))
        assertEquals("bad_time", schedule.add("a", "100", "", "x", now - minute, now))
        repeat(50) { assertNull(schedule.add("m$it", "100", "", "x", now + minute, now)) }
        assertEquals("too_many", schedule.add("one more", "100", "", "x", now + minute, now))
    }

    @Test fun aDamagedFileSendsNothing() {
        val file = file()
        file.writeText("{ not json")
        assertTrue(Schedule(file).list().isEmpty())
    }

    @Test fun aLongListIsSplitIntoFrames() {
        val schedule = Schedule(file())
        repeat(50) { schedule.add("m$it", "100", "", "ص".repeat(1600), now + minute, now) }
        val frames = schedule.frames()
        assertTrue(frames.size > 1)
        frames.forEach { assertTrue(it.toString().toByteArray().size <= 65536) }
        assertEquals(50, frames.sumOf { it.getJSONArray("items").length() })
        assertFalse(frames.last().getBoolean("more"))
    }
}
