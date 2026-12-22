package dev.wasla.wasla

import android.app.*
import android.content.*
import android.content.pm.ServiceInfo
import android.net.*
import android.os.*
import dev.wasla.wasla.core.*
import dev.wasla.wasla.features.*

class ConnectionService : Service(), SessionHost {
    private lateinit var store: PairingStore
    private lateinit var discovery: Discovery
    private lateinit var connectivity: ConnectivityManager
    private var session: Session? = null
    private lateinit var heartbeatWakeLock: PowerManager.WakeLock
    private lateinit var transferWakeLock: PowerManager.WakeLock
    private lateinit var wifiLock: android.net.wifi.WifiManager.WifiLock
    private lateinit var transfers: Transfers
    private lateinit var storage: TransferStorage
    private val transferCommands = java.util.concurrent.Executors.newSingleThreadExecutor()
    // Listing must stay quick, so hashing files for a download has its own thread.
    private val browseCommands = java.util.concurrent.Executors.newSingleThreadExecutor()
    private val diskCommands = java.util.concurrent.Executors.newCachedThreadPool()
    private lateinit var tls: TlsClient
    private val hashCommands = java.util.concurrent.Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val updatePending = java.util.concurrent.atomic.AtomicBoolean(false)
    private val reported = mutableSetOf<String>()
    private val progressNotifications = mutableSetOf<Int>()
    private val features = mutableListOf<Feature>()
    @Volatile private var state = "Connecting"
    @Volatile private var lastError: String? = null
    // Android reports capability changes for things like signal strength, so only a real change of
    // network or addresses may tear the connection down. Callbacks arrive on one thread.
    private var networkKey: String? = null
    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = changed()
        override fun onLost(network: Network) = changed()
        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) = changed()
        override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) = changed()
    }
    private fun changed() {
        val network = connectivity.activeNetwork
        val addresses = connectivity.getLinkProperties(network)?.linkAddresses?.map { it.address.hostAddress }
            ?.filter { it?.contains('.') == true }?.sortedBy { it }
        val key = "$network ${wifi()} $addresses"
        if (key == networkKey) return
        networkKey = key
        discovery.cancel(); session?.networkChanged()
    }
    override fun onCreate() {
        super.onCreate()
        store = PairingStore(this); discovery = Discovery(this)
        connectivity = getSystemService(ConnectivityManager::class.java)
        getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel("connection", "Wasla connection", NotificationManager.IMPORTANCE_LOW))
        startForeground(1, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        heartbeatWakeLock = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Wasla:heartbeat").apply { setReferenceCounted(false) }
        transferWakeLock = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Wasla:transfer").apply { setReferenceCounted(false) }
        wifiLock = (applicationContext.getSystemService(WIFI_SERVICE) as android.net.wifi.WifiManager)
            .createWifiLock(android.net.wifi.WifiManager.WIFI_MODE_FULL_HIGH_PERF, "Wasla:transfer").apply { setReferenceCounted(false) }
        tls = TlsClient(Identity.keyManager())
        storage = TransferStorage(this)
        transferCommands.execute { try { storage.cleanupPending() } catch (_: Exception) { } }
        transfers = Transfers(storage.root, tls, storage::publish, ::transfersChanged) { session?.sendControl(it) }
        transfers.configureBrowse(Browse(Environment.getExternalStorageDirectory()), { FileAccess(this).reason() == null }, storage::publishFolder)
        instance = this
        session = Session(this, tls, Build.MODEL)
        connectivity.registerDefaultNetworkCallback(callback)
        addFeatures()
        transfersChanged()
    }
    private fun addFeatures() {
        features.add(ClipboardFeature(this))
        features.add(LinkFeature(this))
        features.add(MediaFeature(this))
        features.add(PhotosFeature(this))
        features.add(AutoPhotosFeature(this))
        features.add(CallsFeature(this))
        features.add(SmsFeature(this))
        features.add(PhoneBookFeature(this))
        features.add(ScheduleFeature(this))
        features.add(AppIconsFeature(this))
        features.add(PhoneStatus(this))
        features.add(FindPhone(this))
    }
    override fun featureMessage(message: org.json.JSONObject) { main.post { if (instance === this) features.forEach { it.message(message) } } }
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "dev.wasla.wasla.STOP_RING") features.filterIsInstance<FindPhone>().forEach { it.stop() }
        // This service is private. Pairing input originates solely in the in-app scanner bridge.
        intent?.getStringExtra("scan")?.let {
            try { session?.pair(Pairing.parse(it)) } catch (_: Exception) { status(state, "This is not a valid Wasla pairing QR code.") }
        }
        if (store.read() == null && intent?.hasExtra("scan") != true) stopSelf()
        return START_STICKY
    }
    override fun onBind(intent: Intent?): IBinder? = null
    override fun saved() = store.read()
    override fun save(pairing: Pairing) {
        val previous = store.read()
        if (previous != null && (previous.id != pairing.id || previous.fingerprint != pairing.fingerprint)) {
            // Handshake only: durably discard the old peer's queue before saving a new peer.
            transfers.unpair()
            transferCommands.execute { try { storage.cleanupPending(true) } catch (_: Exception) { } }
        }
        store.write(pairing)
    }
    override fun forgetLocally() {
        // Persist cancellation before forgetting pairing, including if the process dies during unpair.
        transfers.unpair(); store.clear()
        transferCommands.execute { try { storage.cleanupPending(true) } catch (_: Exception) { } }
    }
    override fun forget() { forgetLocally(); Handler(mainLooper).post { if (instance === this) { publish(); stopSelf() } } }
    override fun wifi(): Boolean = connectivity.getNetworkCapabilities(connectivity.activeNetwork)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
    override fun discover(id: String) = discovery.find(id)
    @android.annotation.SuppressLint("WakelockTimeout")
    override fun status(value: String, error: String?) {
        state = value
        if (error != null) lastError = error
        Handler(mainLooper).post {
            if (instance !== this) return@post
            // The protocol heartbeat must run with the screen off. The lock is
            // held only by a connected foreground service and released on drop.
            if (state == "Connected" && !heartbeatWakeLock.isHeld) heartbeatWakeLock.acquire()
            if (state != "Connected" && heartbeatWakeLock.isHeld) heartbeatWakeLock.release()
            if (state != "Connected") features.forEach { it.disconnected() }
            getSystemService(NotificationManager::class.java).notify(1, notification())
            publish()
            if (store.read() == null && error != null) stopSelf()
        }
    }
    fun snapshot(): Map<String, Any?> = mapOf("paired" to (saved() != null), "name" to saved()?.name, "status" to state, "error" to lastError,
        "transfers" to transfers.snapshot(),
        "batteryExempt" to getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName))
    private fun publish() { sink?.success(snapshot()); lastError = null }
    fun browsingDisabled() { transfers.cancelBrowse() }
    override fun browseMessage(message: org.json.JSONObject) {
        if (message.getString("type") in DiskRequest.types) return diskMessage(message)
        val peer = saved()?.id ?: return
        browseCommands.execute {
            if (saved()?.id != peer) return@execute
            val req = message.optString("req")
            try {
                require(java.util.UUID.fromString(req).toString() == req)
                FileAccess(this).reason()?.let { throw BrowseFailure(it) }
                val browse = Browse(Environment.getExternalStorageDirectory())
                if (message.getString("type") == "fs_list") browse.listing(req, message.getString("path")).forEach { send(it) }
                else {
                    val paths = message.getJSONArray("paths")
                    val sources = browse.expand((0 until paths.length()).map { paths.getString(it) })
                    val photo = message.optString("photo").takeIf { it == "jpeg" || it == "small" }
                    // Answer now: hashing large files takes longer than the Mac waits.
                    send(Messages.message("fs_queued").put("req", req).put("count", sources.size))
                    sources.forEach { source -> hashCommands.execute {
                        if (photo == null || !PhotoConvert.isPhoto(source.path) || !queueConverted(peer, browse, source, photo)) queueBrowsed(peer, browse, source)
                    } }
                }
            } catch (e: Exception) {
                send(Messages.message("fs_error").put("req", req).put("reason", if (e is BrowseFailure) e.reason else "io"))
            }
        }
    }
    /** Finder's reads and changes. The Mac limits how many run at once. */
    private fun diskMessage(message: org.json.JSONObject) {
        val pairing = saved() ?: return
        diskCommands.execute {
            val reason = FileAccess(this).reason()
            if (reason != null) send(Messages.message("fs_error").put("req", message.optString("req")).put("reason", reason))
            else DiskRequest.run(message, Disk(Environment.getExternalStorageDirectory()), {
                tls.connect(pairing.last ?: Address(pairing.hosts.first(), pairing.port), pairing.fingerprint) { }
            }, ::send)
        }
    }
    /** A converted copy goes as an ordinary staged file. False when it cannot be made; the original goes instead. */
    private fun queueConverted(peer: String, browse: Browse, source: Browse.Source, size: String): Boolean {
        if (saved()?.id != peer || FileAccess(this).reason() != null) return false
        val id = java.util.UUID.randomUUID().toString()
        val out = storage.root.resolve("$id.out")
        return try {
            PhotoConvert.convert(browse.resolve(source.path), out, size)
            val offer = FileOffer(id, PhotoConvert.jpegName(source.path.substringAfterLast('/')), out.length(), FileOffer.hash(out), source.dir)
            if (saved()?.id != peer) throw IllegalStateException()
            transfers.enqueue(offer)
            true
        } catch (_: Exception) { out.delete(); false }
        catch (_: OutOfMemoryError) { out.delete(); false }
    }
    private fun queueBrowsed(peer: String, browse: Browse, source: Browse.Source) {
        if (saved()?.id != peer || FileAccess(this).reason() != null) return
        val id = java.util.UUID.randomUUID().toString()
        val name = source.path.substringAfterLast('/')
        try {
            var offer: FileOffer
            var failed = false
            try {
                val file = browse.resolve(source.path)
                offer = FileOffer(id, name, file.length(), FileOffer.hash(file), source.dir)
            } catch (_: Exception) { offer = FileOffer(id, name, 0, "0".repeat(64), source.dir); failed = true }
            if (saved()?.id == peer) transfers.enqueueBrowse(offer, source.path, failed)
        } catch (_: Exception) { /* The service is stopping. */ }
    }
    override fun fileMessage(message: org.json.JSONObject) { transfers.message(message) }
    override fun dataPeer(peer: Pairing?) { transferCommands.execute { transfers.connected(peer) } }
    fun queue(offer: FileOffer, latch: java.util.concurrent.CountDownLatch, failure: (Exception) -> Unit) {
        val peer = saved()?.id
        transferCommands.execute {
            try { check(peer != null && saved()?.id == peer); transfers.enqueue(offer) }
            catch (e: Exception) { failure(e) }
            finally { latch.countDown() }
        }
    }
    fun cancelTransfer(id: String) { transferCommands.execute { transfers.cancel(id) } }
    fun clearTransfers() { transferCommands.execute { transfers.clear() } }
    @android.annotation.SuppressLint("WakelockTimeout")
    private fun transfersChanged() {
        if (!updatePending.compareAndSet(false, true)) return
        main.postDelayed({
            updatePending.set(false)
            if (instance !== this) return@postDelayed
            val all = transfers.snapshot()
            val active = all.filter { it["state"] == "active" }
            if (active.isNotEmpty()) {
                if (!transferWakeLock.isHeld) transferWakeLock.acquire()
                if (!wifiLock.isHeld) wifiLock.acquire()
            } else {
                if (transferWakeLock.isHeld) transferWakeLock.release()
                if (wifiLock.isHeld) wifiLock.release()
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager.notify(1, notification())
            val activeIds = active.map { transferNotificationId(it["id"] as String) }.toSet()
            (progressNotifications - activeIds).forEach { manager.cancel(it) }
            progressNotifications.clear(); progressNotifications.addAll(activeIds)
            active.forEach { item ->
                val total = item["total"] as Long; val done = item["done"] as Long
                manager.notify(transferNotificationId(item["id"] as String),
                    Notification.Builder(this, "connection").setSmallIcon(R.drawable.ic_connection)
                        .setContentTitle(item["name"] as String)
                        .setContentText("${if (item["direction"] == "in") "Receiving" else "Sending"}: $done / $total bytes")
                        .setProgress(1000, if (total == 0L) 1000 else ((done.toDouble() / total) * 1000).toInt(), false)
                        .setOngoing(true).setOnlyAlertOnce(true).setContentIntent(downloadsIntent()).build())
            }
            all.filter { it["state"] in listOf("done", "failed", "cancelled") }.forEach { item ->
                val id = item["id"] as String
                if (reported.add(id) && !(item["browse"] == true && item["state"] == "done")) manager.notify(transferNotificationId(id),
                    Notification.Builder(this, "connection").setSmallIcon(R.drawable.ic_connection)
                        .setContentTitle(item["name"] as String).setContentText("${item["state"]}${item["reason"]?.let { ": $it" } ?: ""}")
                        .setAutoCancel(true).setContentIntent(downloadsIntent()).build())
            }
            publish()
        }, 200)
    }
    private fun transferNotificationId(id: String) = id.hashCode().let { if (it == 1) 2 else it }
    private fun downloadsIntent(): PendingIntent = PendingIntent.getActivity(this, 10,
        Intent(android.app.DownloadManager.ACTION_VIEW_DOWNLOADS), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    val connected get() = state == "Connected"
    fun autoPhotosChanged() { features.filterIsInstance<AutoPhotosFeature>().forEach { it.changed() } }
    fun unpair() { session?.unpair() }
    fun send(message: org.json.JSONObject) { session?.sendIfConnected(message) }
    override fun sessionReady() {
        NotificationService.instance?.replay()
        main.post { if (instance === this) features.forEach { it.ready() } }
    }
    override fun notificationMessage(message: org.json.JSONObject) {
        val key = message.optString("key")
        val listener = NotificationService.instance
        when (message.getString("type")) {
            "notif_dismiss" -> listener?.dismiss(key)
            "notif_reply" -> {
                val done = { ok: Boolean -> send(Messages.message("notif_reply_result").put("key", key).put("id", message.optString("id")).put("ok", ok)) }
                val text = message.optString("text")
                if (listener == null || text.isEmpty()) done(false) else listener.reply(key, text, done)
            }
        }
    }
    private fun notification(): Notification {
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val active = if (::transfers.isInitialized) transfers.snapshot().firstOrNull { it["state"] == "active" } else null
        val builder = Notification.Builder(this, "connection").setSmallIcon(R.drawable.ic_connection).setContentTitle("Wasla")
            .setContentText(active?.let { "${it["name"]}: ${it["done"]} / ${it["total"]} bytes" } ?: state)
            .setOngoing(true).setContentIntent(open).setCategory(Notification.CATEGORY_SERVICE)
        active?.let {
            val total = it["total"] as Long; val done = it["done"] as Long
            builder.setProgress(1000, if (total == 0L) 1000 else ((done.toDouble() / total) * 1000).toInt(), false)
        }
        return builder.build()
    }
    override fun onDestroy() {
        instance = null
        features.forEach { it.close() }
        connectivity.unregisterNetworkCallback(callback)
        discovery.close(); session?.close(); session = null
        transferCommands.shutdown()
        browseCommands.shutdownNow()
        hashCommands.shutdownNow()
        diskCommands.shutdownNow()
        transfers.close()
        if (heartbeatWakeLock.isHeld) heartbeatWakeLock.release()
        if (transferWakeLock.isHeld) transferWakeLock.release()
        if (wifiLock.isHeld) wifiLock.release()
        main.removeCallbacksAndMessages(null)
        val notifications = getSystemService(NotificationManager::class.java)
        progressNotifications.forEach { notifications.cancel(it) }
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
    companion object {
        @Volatile var instance: ConnectionService? = null
        var sink: io.flutter.plugin.common.EventChannel.EventSink? = null
        fun start(context: Context, scan: String? = null) {
            context.startForegroundService(Intent(context, ConnectionService::class.java).apply { if (scan != null) putExtra("scan", scan) })
        }
    }
}

class RestartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action !in listOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED)) return
        // A reboot clears alarms. Scheduled messages do not depend on being paired or connected.
        val result = goAsync()
        ScheduledSms.run(context) { result.finish() }
        if (PairingStore(context).read() != null) ConnectionService.start(context)
    }
}
