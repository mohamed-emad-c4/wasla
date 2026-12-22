package dev.wasla.wasla

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import dev.wasla.wasla.core.Address
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Each discovery attempt owns its listener, callbacks and multicast lock. */
class Discovery(context: Context) : AutoCloseable {
    private val nsd = context.getSystemService(NsdManager::class.java)
    private val wifi = context.applicationContext.getSystemService(WifiManager::class.java)
    private val monitor = Any()
    private var active: NsdManager.DiscoveryListener? = null
    private var latch: CountDownLatch? = null
    private var multicast: WifiManager.MulticastLock? = null
    private var closed = false
    private val infoCallbacks = mutableListOf<NsdManager.ServiceInfoCallback>()
    // Pre-34 Android cannot cancel resolveService. Keep at most one outstanding
    // platform-owned resolution, and discard its result after the attempt ends.
    private var legacyResolving = false

    @Suppress("DEPRECATION")
    fun find(id: String): List<Address> {
        val done = CountDownLatch(1)
        val found = mutableListOf<Address>()
        var accepting = true
        val seen = mutableSetOf<String>()
        fun accept(service: NsdServiceInfo) {
            synchronized(monitor) {
                if (!accepting || closed) return
                if (service.attributes["id"]?.toString(Charsets.UTF_8) != id ||
                    service.attributes["v"]?.toString(Charsets.UTF_8) != "1") return
                val hosts = if (Build.VERSION.SDK_INT >= 34) service.hostAddresses else listOfNotNull(service.host)
                hosts.forEach { host -> host.hostAddress?.let { found.add(Address(it, service.port)) } }
                if (found.isNotEmpty()) done.countDown()
            }
        }
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(type: String) { }
            override fun onDiscoveryStopped(type: String) { done.countDown() }
            override fun onStartDiscoveryFailed(type: String, error: Int) { done.countDown() }
            override fun onStopDiscoveryFailed(type: String, error: Int) { done.countDown() }
            override fun onServiceLost(info: NsdServiceInfo) { }
            override fun onServiceFound(info: NsdServiceInfo) {
                synchronized(monitor) {
                    if (!accepting || closed || seen.size >= 16 || !seen.add(info.serviceName)) return
                    if (Build.VERSION.SDK_INT >= 34) {
                        val callback = object : NsdManager.ServiceInfoCallback {
                            override fun onServiceInfoCallbackRegistrationFailed(error: Int) { }
                            override fun onServiceInfoCallbackUnregistered() { }
                            override fun onServiceLost() { }
                            override fun onServiceUpdated(service: NsdServiceInfo) { accept(service) }
                        }
                        try {
                            nsd.registerServiceInfoCallback(info, { it.run() }, callback)
                            infoCallbacks.add(callback)
                        } catch (_: Exception) { }
                    } else if (!legacyResolving) {
                        legacyResolving = true
                        try {
                            nsd.resolveService(info, object : NsdManager.ResolveListener {
                                override fun onResolveFailed(service: NsdServiceInfo, error: Int) { synchronized(monitor) { legacyResolving = false } }
                                override fun onServiceResolved(service: NsdServiceInfo) {
                                    synchronized(monitor) { legacyResolving = false; accept(service) }
                                }
                            })
                        } catch (_: Exception) { legacyResolving = false }
                    }
                }
            }
        }
        try {
            synchronized(monitor) {
                if (closed) return emptyList()
                latch = done
                multicast = wifi.createMulticastLock("Wasla discovery").apply { setReferenceCounted(false); acquire() }
                active = listener
                nsd.discoverServices("_wasla._tcp.", NsdManager.PROTOCOL_DNS_SD, listener)
            }
            done.await(3, TimeUnit.SECONDS)
        } finally {
            synchronized(monitor) { accepting = false; stop() }
        }
        return synchronized(monitor) { found.toList() }
    }
    private fun stop() {
        active?.let { try { nsd.stopServiceDiscovery(it) } catch (_: Exception) { } }; active = null
        if (Build.VERSION.SDK_INT >= 34) {
            infoCallbacks.forEach { try { nsd.unregisterServiceInfoCallback(it) } catch (_: Exception) { } }
            infoCallbacks.clear()
        }
        multicast?.let { if (it.isHeld) it.release() }; multicast = null
        latch?.countDown(); latch = null
    }
    fun cancel() = synchronized(monitor) { stop() }
    override fun close() = synchronized(monitor) { closed = true; stop() }
}
