package dev.wasla.wasla

import android.app.*
import android.content.*
import android.content.pm.ServiceInfo
import android.net.*
import android.os.*
import dev.wasla.wasla.core.*

class ConnectionService : Service(), SessionHost {
    private lateinit var store: PairingStore
    private lateinit var discovery: Discovery
    private lateinit var connectivity: ConnectivityManager
    private var session: Session? = null
    private lateinit var heartbeatWakeLock: PowerManager.WakeLock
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
        instance = this
        session = Session(this, TlsClient(Identity.keyManager()), Build.MODEL)
        connectivity.registerDefaultNetworkCallback(callback)
    }
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // This service is private. Pairing input originates solely in the in-app scanner bridge.
        intent?.getStringExtra("scan")?.let {
            try { session?.pair(Pairing.parse(it)) } catch (_: Exception) { status(state, "This is not a valid Wasla pairing QR code.") }
        }
        if (store.read() == null && intent?.hasExtra("scan") != true) stopSelf()
        return START_STICKY
    }
    override fun onBind(intent: Intent?): IBinder? = null
    override fun saved() = store.read()
    override fun save(pairing: Pairing) { store.write(pairing) }
    override fun forgetLocally() { store.clear() }
    override fun forget() { store.clear(); Handler(mainLooper).post { if (instance === this) { publish(); stopSelf() } } }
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
            getSystemService(NotificationManager::class.java).notify(1, notification())
            publish()
            if (store.read() == null && error != null) stopSelf()
        }
    }
    fun snapshot(): Map<String, Any?> = mapOf("paired" to (saved() != null), "name" to saved()?.name, "status" to state, "error" to lastError,
        "batteryExempt" to getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName))
    private fun publish() { sink?.success(snapshot()); lastError = null }
    fun unpair() { session?.unpair() }
    private fun notification(): Notification {
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return Notification.Builder(this, "connection").setSmallIcon(R.drawable.ic_connection).setContentTitle("Wasla")
            .setContentText(state).setOngoing(true).setContentIntent(open).setCategory(Notification.CATEGORY_SERVICE).build()
    }
    override fun onDestroy() {
        instance = null
        connectivity.unregisterNetworkCallback(callback)
        discovery.close(); session?.close(); session = null
        if (heartbeatWakeLock.isHeld) heartbeatWakeLock.release()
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
        if (intent.action in listOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED) && PairingStore(context).read() != null) {
            ConnectionService.start(context)
        }
    }
}
