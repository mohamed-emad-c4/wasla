package dev.wasla.wasla.core

import java.net.Socket
import java.net.SocketTimeoutException

interface SessionHost {
    fun browseMessage(message: org.json.JSONObject) {}
    fun fileMessage(message: org.json.JSONObject) {}
    fun dataPeer(peer: Pairing?) {}
    /** Called on the connection thread after every welcome. */
    fun sessionReady() {}
    /** Any message the session does not handle itself. Called on the connection thread. */
    fun featureMessage(message: org.json.JSONObject) {}
    fun notificationMessage(message: org.json.JSONObject) {}
    fun saved(): Pairing?
    fun save(pairing: Pairing)
    fun forget()
    fun forgetLocally() = forget()
    fun wifi(): Boolean
    fun discover(id: String): List<Address>
    fun status(value: String, error: String? = null)
}

/** One worker for the service lifetime. Commands cancel its socket and wake its wait. */
class Session(private val host: SessionHost, private val tls: ConnectionClient, private val phoneName: String) : AutoCloseable {
    private val lock = Object()
    private var running = true
    private var generation = 0L
    private var pending: Pairing? = null
    private var socket: Socket? = null
    @Volatile private var connected = false
    private var stoppedForRePair = false
    private var unpairRequested = false
    private val backoff = Backoff()
    private val commands = java.util.concurrent.ConcurrentLinkedQueue<org.json.JSONObject>()
    fun sendControl(message: org.json.JSONObject) { commands.add(message); flushSoon() }
    /** For notifications: nothing is kept while the connection is down. */
    fun sendIfConnected(message: org.json.JSONObject) { if (connected) { commands.add(message); flushSoon() } }
    // The connection thread waits up to a second in its read, so queued messages get their own writer.
    private val writeLock = Any()
    private val writer = java.util.concurrent.Executors.newSingleThreadExecutor()
    private fun flushSoon() {
        try {
            writer.execute {
                val s = synchronized(lock) { socket.takeIf { connected } } ?: return@execute
                try { flush(s) } catch (_: Exception) { s.close() }
            }
        } catch (_: java.util.concurrent.RejectedExecutionException) { /* closing */ }
    }
    private fun write(s: Socket, message: org.json.JSONObject) = synchronized(writeLock) { Frames.write(s.getOutputStream(), message) }
    private fun flush(s: Socket) = synchronized(writeLock) { while (true) { val command = commands.poll() ?: break; Frames.write(s.getOutputStream(), command) } }
    private val worker = Thread({ try { loop() } catch (_: InterruptedException) { } }, "Wasla connection").apply { start() }

    fun pair(pairing: Pairing) = synchronized(lock) { pending = pairing; stoppedForRePair = false; change() }
    fun networkChanged() = synchronized(lock) { change() }
    fun unpair() = synchronized(lock) {
        pending = null
        unpairRequested = true
        generation++; backoff.reset()
        host.forgetLocally()
        // The worker sends the protocol message before the service is stopped.
        // Cancelling an unconnected socket makes offline unpair prompt.
        if (!connected) socket?.close()
        lock.notifyAll()
    }
    private fun finishUnpair() = synchronized(lock) {
        if (!unpairRequested) return@synchronized
        if (connected) try { socket?.let { write(it, Messages.message("unpair")) } } catch (_: Exception) { }
        unpairRequested = false; pending = null; host.forget(); stoppedForRePair = false; change()
        host.status("Connecting")
    }
    private fun change() { generation++; backoff.reset(); socket?.close(); lock.notifyAll() }
    private fun current(g: Long) = synchronized(lock) { running && generation == g }
    private fun pause(ms: Long, g: Long) = synchronized(lock) { if (running && generation == g && !unpairRequested) lock.wait(ms) }
    private fun loop() {
        while (synchronized(lock) { running }) {
            finishUnpair()
            val (g, pairing) = synchronized(lock) { generation to (pending ?: host.saved()) }
            if (pairing == null || synchronized(lock) { stoppedForRePair }) { pause(0, g); continue }
            if (!host.wifi()) { host.status("Waiting for Wi-Fi"); pause(0, g); continue }
            host.status("Connecting")
            try {
                val addresses = (host.discover(pairing.id) + listOfNotNull(pairing.last) + pairing.hosts.map { Address(it, pairing.port) }).distinct()
                var welcomed = false
                for (address in addresses) {
                    if (!current(g)) break
                    try {
                        val s = tls.connect(address, pairing.fingerprint) { candidate ->
                            synchronized(lock) { if (!current(g)) { candidate.close(); error("Cancelled") }; socket = candidate }
                        }
                        Frames.write(s.getOutputStream(), Messages.hello(phoneName, pairing.code))
                        val first = Frames.read(s.getInputStream())
                        if (first.getString("type") == "reject") {
                            val reason = first.getString("reason")
                            synchronized(lock) {
                                if (current(g) && pending == null && reason == "not_paired") { stoppedForRePair = true; host.status("Needs pairing again") }
                            }
                            throw Rejected(reason)
                        }
                        require(first.getString("type") == "welcome" && first.getString("id") == pairing.id)
                        synchronized(lock) {
                            if (!current(g) || unpairRequested) error("Cancelled")
                            host.save(pairing.copy(code = null, name = first.getString("name"), last = address))
                            pending = null; connected = true; backoff.reset(); host.status("Connected")
                            host.dataPeer(pairing.copy(code = null, last = address))
                        }
                        host.sessionReady()
                        welcomed = true
                        keepAlive(s, g)
                        break
                    } catch (e: Rejected) { throw e }
                    catch (e: Exception) { if (welcomed) throw e }
                    finally { finishUnpair(); synchronized(lock) { connected = false; host.dataPeer(null); commands.clear(); socket?.close(); socket = null } }
                }
            } catch (e: Rejected) {
                synchronized(lock) {
                    if (current(g) && pending != null) { pending = null; host.status("Connecting", "Pairing failed: ${e.message}. Scan a fresh QR code.") }
                }
            } catch (_: Exception) { }
            if (current(g) && !synchronized(lock) { stoppedForRePair }) {
                host.status(if (host.wifi()) "Connecting" else "Waiting for Wi-Fi")
                synchronized(lock) { if (current(g)) pause(backoff.nextMillis(), g) }
            }
        }
    }
    private fun keepAlive(s: Socket, g: Long) {
        val reader = FrameReader()
        s.soTimeout = 1000
        var received = System.nanoTime(); var ping = received
        while (current(g)) {
            if (synchronized(lock) { unpairRequested }) return
            flush(s)
            val now = System.nanoTime()
            if ((now - received) / 1_000_000 >= 25000) throw SocketTimeoutException("Peer silent")
            if ((now - ping) / 1_000_000 >= 10000) { write(s, Messages.message("ping")); ping = now }
            s.soTimeout = (25000 - (now - received) / 1_000_000).toInt().coerceIn(1, 1000)
            val message = try { reader.poll(s.getInputStream()) } catch (_: SocketTimeoutException) { null }
            if (message != null) {
                when (message.getString("type")) {
                    "ping" -> write(s, Messages.message("pong"))
                    "fs_list", "fs_get", "fs_read", "fs_write", "fs_replace", "fs_mkdir", "fs_delete", "fs_move" -> host.browseMessage(message)
                    "file_offer", "file_cancel" -> host.fileMessage(message)
                    "notif_dismiss", "notif_reply" -> host.notificationMessage(message)
                    "pong", "file_accept", "file_get", "file_data", "file_done", "file_error" -> {}
                    "unpair" -> { synchronized(lock) { if (current(g)) { host.forget(); generation++; host.status("Connecting") } }; return }
                    else -> host.featureMessage(message)
                }
                received = System.nanoTime()
            }
        }
    }
    override fun close() { synchronized(lock) { running = false; change() }; worker.interrupt(); worker.join(); writer.shutdownNow() }
    private class Rejected(reason: String) : Exception(reason)
}
