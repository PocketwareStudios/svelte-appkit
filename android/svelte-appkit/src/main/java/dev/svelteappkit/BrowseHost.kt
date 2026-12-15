package dev.svelteappkit

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.net.Inet4Address

/**
 * The host side of packages/svelte-appkit/src/discovery.ts on Android: NsdManager finds DNS-SD
 * (Bonjour) services and resolves each to an address and port. The counterpart of
 * SvelteNativeCore/BrowseHost.swift, with the same `__browseEvent` calls.
 *
 * Before Android 14 NsdManager resolves one service at a time, so resolves are queued.
 */
@Suppress("DEPRECATION") // resolveService: its replacement (registerServiceInfoCallback) needs API 34
class BrowseHost(context: Context, private val callJS: (String) -> Unit) {
    private val handler = Handler(Looper.getMainLooper())
    private val nsd = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val browsers = mutableMapOf<Int, NsdManager.DiscoveryListener>()
    private val queue = ArrayDeque<Pair<Int, NsdServiceInfo>>()
    private var resolving = false

    private fun emit(id: Int, type: String, name: String, host: String = "", port: Int = 0) {
        handler.post {
            callJS("__browseEvent($id, ${JSONObject.quote(type)}, ${JSONObject.quote(name)}, ${JSONObject.quote(host)}, $port)")
        }
    }

    fun start(id: Int, type: String) {
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) = Unit
            override fun onDiscoveryStopped(serviceType: String) = Unit
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                emit(id, "error", "discovery failed ($errorCode)")
            }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) = Unit
            override fun onServiceFound(info: NsdServiceInfo) {
                handler.post { if (browsers[id] != null) enqueue(id, info) }
            }
            override fun onServiceLost(info: NsdServiceInfo) = emit(id, "lost", info.serviceName)
        }
        browsers[id] = listener
        nsd.discoverServices(type, NsdManager.PROTOCOL_DNS_SD, listener)
    }

    fun stop(id: Int) {
        val listener = browsers.remove(id) ?: return
        runCatching { nsd.stopServiceDiscovery(listener) }
    }

    private fun enqueue(id: Int, info: NsdServiceInfo) {
        queue.addLast(id to info)
        resolveNext()
    }

    private fun resolveNext() {
        if (resolving) return
        val (id, info) = queue.removeFirstOrNull() ?: return
        resolving = true
        nsd.resolveService(info, object : NsdManager.ResolveListener {
            override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) = next()

            override fun onServiceResolved(info: NsdServiceInfo) {
                // IPv4 only, as on Apple (an IPv6 address would need brackets in a ws:// URL).
                val host = info.host
                if (browsers[id] != null && host is Inet4Address) emit(id, "found", info.serviceName, host.hostAddress ?: "", info.port)
                next()
            }

            private fun next() = handler.post {
                resolving = false
                resolveNext()
            }.let { }
        })
    }
}
