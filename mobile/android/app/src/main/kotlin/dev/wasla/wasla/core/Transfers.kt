package dev.wasla.wasla.core

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.Socket
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** A prepared, still hidden destination. commit is short; close removes uncommitted output. */
interface FilePublication : AutoCloseable {
    val name: String
    fun commit()
}

/** Two independent lanes. All disk work runs away from Session's heartbeat thread. */
class Transfers(private val root: File, private val tls: ConnectionClient,
                private val publish: (File, String, () -> Boolean) -> FilePublication,
                private val changed: () -> Unit,
                private val control: (JSONObject) -> Unit) : AutoCloseable {
    private var browse: Browse? = null
    private var gate: () -> Boolean = { false }
    private var folderPublish: ((File, String, String, () -> Boolean) -> FilePublication)? = null
    fun configureBrowse(value: Browse, allowed: () -> Boolean, publication: (File, String, String, () -> Boolean) -> FilePublication) {
        synchronized(lock) { browse = value; gate = allowed; folderPublish = publication; if (!gate()) cancelBrowse() }
    }
    private data class Entry(val offer: FileOffer, val direction: String, var state: String = "queued",
                             var done: Long = 0, var reason: String? = null, var finalName: String? = null,
                             val source: String? = null, var hidden: Boolean = false, @Volatile var socket: Socket? = null)
    private val entries = linkedMapOf<String, Entry>()
    private val lock = Object()
    private var peer: Pairing? = null
    private var alive = true
    private var acceptOffers = true
    private val commands = Executors.newSingleThreadExecutor()
    private val watchdog = Executors.newScheduledThreadPool(1)
    private val workers: List<Thread>
    init {
        root.mkdirs()
        val saved = root.resolve("queue.json")
        if (saved.exists()) {
            val array = JSONArray(saved.readText())
            for (i in 0 until array.length()) {
                val m = array.getJSONObject(i); val offer = FileOffer.parse(m)
                entries[offer.id] = Entry(offer, m.getString("direction"), m.getString("state").let { if (it == "active") "queued" else it },
                    done = if (m.getString("state") == "done") offer.size else 0,
                    reason = m.optString("reason").ifEmpty { null }, finalName = m.optString("finalName").ifEmpty { null }, hidden = m.optBoolean("hidden"), source = if (m.has("source")) m.getString("source") else null)
            }
        }
        cleanup()
        watchdog.scheduleAtFixedRate({ synchronized(lock) { cleanup() } }, 1, 1, TimeUnit.DAYS)
        workers = listOf("in", "out").map { direction -> Thread({ try { lane(direction) } catch (_: InterruptedException) { } }, "Wasla file $direction").apply { start() } }
    }
    private fun cleanup() {
        val cutoff = System.currentTimeMillis() - TimeUnit.DAYS.toMillis(7)
        root.listFiles()?.forEach { candidate ->
            val state = entries[candidate.nameWithoutExtension]?.state
            val terminal = state in listOf("done", "failed", "cancelled")
            val old = candidate.lastModified() < cutoff
            val delete = when (candidate.extension) {
                "part" -> terminal || old && state != "active"
                "staging" -> old
                "out" -> terminal || old && state == null
                else -> false
            }
            if (delete) candidate.delete()
        }
    }
    private fun ownedFile(e: Entry) = root.resolve(e.offer.id + if (e.direction == "in") ".part" else ".out")
    private fun source(e: Entry): File {
        if (e.source == null) return ownedFile(e)
        if (!gate()) throw TransferFailure("cancelled")
        return try { browse!!.resolve(e.source) } catch (_: Exception) { throw TransferFailure("changed") }
    }
    fun cancelBrowse() = synchronized(lock) {
        // A folder on an offer means it came from, or goes to, the file browser.
        entries.values.filter { it.source != null || it.offer.dir != null }.forEach { cancel(it.offer.id) }
    }
    fun enqueueBrowse(offer: FileOffer, path: String, failed: Boolean = false) = synchronized(lock) {
        check(alive)
        entries[offer.id] = Entry(offer, "out", state = if (failed) "failed" else if (gate()) "queued" else "cancelled", source = path, reason = if (failed) "io" else null)
        persist(); lock.notifyAll(); changed()
    }
    private fun persist() {
        val array = JSONArray()
        entries.values.forEach { e -> array.put(e.offer.message().put("direction", e.direction).put("state", e.state)
            .put("reason", e.reason).put("finalName", e.finalName).put("hidden", e.hidden).put("source", e.source)) }
        val temp = root.resolve("queue.tmp")
        temp.outputStream().use { it.write(array.toString().toByteArray()); it.fd.sync() }
        Files.move(temp.toPath(), root.resolve("queue.json").toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
    }
    fun snapshot(): List<Map<String, Any?>> = synchronized(lock) { entries.values.filter { !it.hidden }.map {
        mapOf("id" to it.offer.id, "name" to (it.finalName ?: FileNames.sanitize(it.offer.name)), "direction" to it.direction,
            "total" to it.offer.size, "browse" to (it.source != null || it.direction == "out" && it.offer.dir != null), "done" to it.done, "state" to it.state, "reason" to it.reason)
    } }
    fun connected(value: Pairing?) = synchronized(lock) {
        if (value != null) {
            acceptOffers = true
            entries.values.filter { it.state == "cancelled" }.forEach { control(Messages.message("file_cancel").put("id", it.offer.id)) }
        }
        peer = value
        if (value == null) entries.values.forEach { it.socket?.close() }
        lock.notifyAll()
    }
    fun enqueue(offer: FileOffer) = synchronized(lock) {
        check(alive); require(!entries.containsKey(offer.id)); require(root.resolve("${offer.id}.out").isFile)
        entries[offer.id] = Entry(offer, "out")
        try { persist() } catch (e: Exception) { entries.remove(offer.id); throw e }
        lock.notifyAll(); changed()
    }
    fun message(m: JSONObject) { commands.execute {
        if (m.getString("type") == "file_cancel") cancel(m.getString("id"), false)
        else synchronized(lock) {
            if (!alive || !acceptOffers) return@synchronized
            val offer = FileOffer.parse(m); val old = entries[offer.id]
            if (old != null) {
                if (old.offer.size != offer.size || old.offer.sha256 != offer.sha256 || old.offer.dir != offer.dir || old.direction != "in") {
                    control(Messages.message("file_cancel").put("id", offer.id)); return@synchronized
                }
                // Tell the sender to stop, or it would keep offering a file that can never start.
                if (old.state == "cancelled" || old.state == "failed") {
                    control(Messages.message("file_cancel").put("id", offer.id)); return@synchronized
                }
                if (old.state == "done") { old.state = "queued" }
            } else entries[offer.id] = Entry(offer, "in")
            persist(); lock.notifyAll(); changed()
        }
    } }
    fun cancel(id: String, notifyPeer: Boolean = true) = synchronized(lock) {
        entries[id]?.let { e -> if (e.state in listOf("queued", "active")) {
            e.state = "cancelled"; e.reason = "cancelled"; e.socket?.close(); ownedFile(e).delete(); persist(); changed()
            if (notifyPeer) control(Messages.message("file_cancel").put("id", id))
        } }
        lock.notifyAll()
    }
    fun clear() = synchronized(lock) {
        entries.values.filter { it.state in listOf("done", "failed", "cancelled") }.forEach { it.hidden = true }
        persist(); changed()
    }
    fun unpair() = synchronized(lock) {
        peer = null; acceptOffers = false
        entries.values.forEach { it.state = "cancelled"; it.socket?.close(); ownedFile(it).delete() }
        root.listFiles()?.filter { it.extension in listOf("part", "out", "staging", "publish") }?.forEach { it.delete() }
        entries.clear(); persist(); lock.notifyAll(); changed()
    }
    private fun lane(direction: String) {
        while (true) {
            val pair = synchronized(lock) {
                while (alive && (peer == null || entries.values.none { it.direction == direction && it.state == "queued" })) lock.wait()
                if (!alive) return
                val e = entries.values.first { it.direction == direction && it.state == "queued" }
                e.state = "active"; persist(); changed(); e to peer!!
            }
            val (e, p) = pair; val backoff = Backoff()
            while (synchronized(lock) { alive && peer == p && e.state == "active" }) {
                val lastIo = java.util.concurrent.atomic.AtomicLong(System.nanoTime())
                val timer = watchdog.scheduleAtFixedRate({ if (System.nanoTime() - lastIo.get() > TimeUnit.SECONDS.toNanos(30)) e.socket?.close() }, 1, 1, TimeUnit.SECONDS)
                try {
                    val cancelled = { synchronized(lock) { !alive || e.state !in listOf("active", "done") || peer != p } }
                    if (e.direction == "out") {
                        try {
                            val original = source(e)
                            if (!original.isFile || original.length() != e.offer.size || FileOffer.hash(original, cancelled) != e.offer.sha256) throw TransferFailure("changed")
                        } catch (failure: TransferFailure) { throw failure }
                        catch (_: Exception) { throw TransferFailure("io") }
                    }
                    val prefix = if (e.direction == "in" && e.finalName == null) FileOffer.digest(ownedFile(e), cancelled) else null
                    lastIo.set(System.nanoTime())
                    val socket = tls.connect(p.last ?: Address(p.hosts.first(), p.port), p.fingerprint) { s -> synchronized(lock) {
                        if (!alive || e.state != "active" || peer != p) { s.close(); error("Cancelled") }; e.socket = s
                    } }
                    socket.soTimeout = 30000
                    if (e.direction == "in" && e.offer.dir != null) {
                        val reason = try {
                            if (!gate()) "io" else if (browse!!.resolve(e.offer.dir).isDirectory) null else "not_found"
                        } catch (failure: BrowseFailure) { if (failure.reason == "not_found") "not_found" else "io" }
                        if (reason != null) throw TransferFailure(reason)
                    }
                    val progress: (Long) -> Unit = { n -> lastIo.set(System.nanoTime()); synchronized(lock) { e.done = n }; changed() }
                    val name = if (e.direction == "out") FileData.send(e.offer, source(e), socket.getInputStream(), socket.getOutputStream(), cancelled, progress, checkSource = false, openSource = { source(e) })
                    else if (e.finalName != null) e.finalName!!
                    else {
                        FileData.receive(e.offer, ownedFile(e), socket.getInputStream(), socket.getOutputStream(), cancelled, progress, prefix!!, { root.usableSpace >= e.offer.size - ownedFile(e).length() + 1024 * 1024 }) { partial, safe ->
                            (if (e.offer.dir == null) publish(partial, safe, cancelled) else folderPublish!!(partial, safe, e.offer.dir, cancelled)).use { destination ->
                                synchronized(lock) {
                                    if (cancelled()) throw TransferFailure("cancelled")
                                    destination.commit()
                                    destination.name.also { e.finalName = it; e.done = e.offer.size; e.state = "done"; persist() }
                                }
                            }
                        }
                    }
                    synchronized(lock) {
                        if (cancelled()) throw TransferFailure("cancelled")
                        e.finalName = name; e.done = e.offer.size; e.state = "done"; persist(); ownedFile(e).delete(); changed()
                    }
                    if (e.direction == "in") Frames.write(socket.getOutputStream(), Messages.message("file_done").put("id", e.offer.id).put("name", name))
                    break
                } catch (failure: TransferFailure) {
                    synchronized(lock) {
                        if (e.state == "active" && failure.reason != "busy") {
                            if (e.direction == "in" && failure.reason !in listOf("hash_mismatch", "no_space")) try {
                                e.socket?.let { Frames.write(it.getOutputStream(), Messages.message("file_error").put("id", e.offer.id).put("reason", failure.reason)) }
                            } catch (_: Exception) { }
                            e.state = if (failure.reason == "cancelled") "cancelled" else "failed"
                            e.reason = failure.reason; ownedFile(e).delete(); persist(); changed()
                        }
                    }
                } catch (_: IllegalArgumentException) {
                    synchronized(lock) { if (e.state == "active") { e.state = "failed"; e.reason = "io"; ownedFile(e).delete(); persist(); changed() } }
                } catch (_: Exception) { /* broken transport resumes, with the same id and partial */ }
                finally {
                    timer.cancel(false)
                    synchronized(lock) {
                        e.socket?.close(); e.socket = null
                        // A cancel can race opening the partial; delete again after streams close.
                        if (e.state in listOf("cancelled", "failed")) ownedFile(e).delete()
                    }
                }
                synchronized(lock) {
                    if (alive && e.state == "active" && peer == p) {
                        e.state = "queued"; persist(); changed()
                        val retryAt = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(backoff.nextMillis())
                        while (alive && e.state == "queued" && peer == p) {
                            val remaining = TimeUnit.NANOSECONDS.toMillis(retryAt - System.nanoTime())
                            if (remaining <= 0) break
                            lock.wait(remaining.coerceAtLeast(1))
                        }
                        if (alive && e.state == "queued" && peer == p) { e.state = "active"; persist(); changed() }
                    }
                }
            }
            synchronized(lock) { if (e.state == "active") { e.state = "queued"; persist(); changed() } }
        }
    }
    override fun close() {
        synchronized(lock) { alive = false; peer = null; entries.values.forEach { it.socket?.close() }; lock.notifyAll() }
        commands.shutdownNow(); watchdog.shutdownNow(); workers.forEach { it.interrupt(); it.join(2000) }
    }
}
