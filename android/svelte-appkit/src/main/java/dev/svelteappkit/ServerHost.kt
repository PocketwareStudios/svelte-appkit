package dev.svelteappkit

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import android.util.Log
import org.java_websocket.WebSocket
import org.java_websocket.WebSocketImpl
import org.java_websocket.drafts.Draft
import org.java_websocket.drafts.Draft_6455
import org.java_websocket.framing.CloseFrame
import org.java_websocket.framing.Framedata
import org.java_websocket.handshake.ClientHandshake
import org.java_websocket.server.WebSocketServer
import org.json.JSONArray
import org.json.JSONObject
import java.net.BindException
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.nio.ByteBuffer
import java.nio.charset.StandardCharsets

/**
 * The host side of packages/svelte-appkit/src/server.ts on Android: a WebSocket server on
 * Java-WebSocket, advertised with NsdManager (DNS-SD, what Bonjour browsers see) when asked.
 * The Android counterpart of SvelteNativeCore/ServerHost.swift, with the same `__serverEvent` calls.
 *
 * Java-WebSocket calls back on its own threads; every call into JS is posted to the main thread,
 * and the connection ids live there too.
 */
class ServerHost(context: Context, private val callJS: (String) -> Unit) {
    private val handler = Handler(Looper.getMainLooper())
    private val nsd = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val servers = mutableMapOf<Int, Server>()
    private val sockets = mutableMapOf<Int, Pair<Int, WebSocket>>() // conn id → (server id, socket)
    private var nextConnection = 1

    private fun emit(server: Int, conn: Int, type: String, data: String = "", code: Int = 0) {
        handler.post { callJS("__serverEvent($server, $conn, ${JSONObject.quote(type)}, ${JSONObject.quote(data)}, $code)") }
    }

    private inner class Server(
        val id: Int,
        port: Int,
        private val serviceType: String,
        private val serviceName: String,
    ) : WebSocketServer(InetSocketAddress(port), listOf(ClosingDraft())) {
        var registration: NsdManager.RegistrationListener? = null
        @Volatile var started = false

        override fun onStart() {
            started = true
            val info = JSONObject().put("port", port).put("addresses", JSONArray(localAddresses()))
            emit(id, 0, "listening", info.toString())
            if (serviceType.isNotEmpty()) handler.post { advertise() }
        }

        override fun onOpen(conn: WebSocket, handshake: ClientHandshake) {
            val remote = conn.remoteSocketAddress?.address?.hostAddress ?: ""
            handler.post {
                val connId = nextConnection++
                conn.setAttachment(connId)
                sockets[connId] = id to conn
                callJS("__serverEvent($id, $connId, \"connection\", ${JSONObject.quote(remote)}, 0)")
            }
        }

        // Every per-connection event goes through the main thread after onOpen's post, so the id is set.
        private fun later(conn: WebSocket, block: (Int) -> Unit) {
            handler.post { conn.getAttachment<Int>()?.let(block) }
        }

        override fun onMessage(conn: WebSocket, message: String) = later(conn) { emit(id, it, "message", message) }

        override fun onMessage(conn: WebSocket, message: ByteBuffer) = later(conn) {
            emit(id, it, "message", StandardCharsets.UTF_8.decode(message).toString())
        }

        override fun onWebsocketPong(conn: WebSocket, f: Framedata) = later(conn) { emit(id, it, "pong") }

        override fun onClose(conn: WebSocket, code: Int, reason: String?, remote: Boolean) {
            // The client's own close frame wins over what the library made of the end (see ClosingDraft).
            val frame = (conn.draft as? ClosingDraft)?.received
            later(conn) {
                if (sockets.remove(it) != null) emit(id, it, "close", frame?.message ?: reason ?: "", frame?.closeCode ?: code)
            }
        }

        override fun onError(conn: WebSocket?, ex: Exception) {
            if (conn != null) return later(conn) { emit(id, it, "error", ex.message ?: ex.javaClass.simpleName) }
            // No connection: the listener itself failed (port taken...).
            val inUse = ex is BindException && ex.message?.contains("in use") == true
            val message = if (inUse) "Address already in use" else ex.message ?: ex.javaClass.simpleName
            emit(id, 0, "error", "cannot listen on port $port: $message", if (inUse) ADDRESS_IN_USE else 0)
            if (!started) handler.post { forget(id) }
        }

        private fun advertise() {
            val info = NsdServiceInfo().apply {
                serviceName = this@Server.serviceName.ifEmpty { "svelte-appkit" }
                serviceType = this@Server.serviceType
                port = this@Server.port
            }
            val listener = object : NsdManager.RegistrationListener {
                override fun onServiceRegistered(info: NsdServiceInfo) = Unit
                override fun onRegistrationFailed(info: NsdServiceInfo, error: Int) {
                    Log.w(TAG, "DNS-SD registration failed ($error)")
                }
                override fun onServiceUnregistered(info: NsdServiceInfo) = Unit
                override fun onUnregistrationFailed(info: NsdServiceInfo, error: Int) = Unit
            }
            registration = listener
            nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener)
        }
    }

    /**
     * Remembers the client's close frame. Java-WebSocket answers that frame first and records its code
     * after; a client that hangs up as soon as it has the answer can get in between, and the library
     * then reports 1006 for a normal close. One draft per connection (copyInstance).
     */
    private class ClosingDraft : Draft_6455() {
        @Volatile var received: CloseFrame? = null

        override fun copyInstance(): Draft = ClosingDraft()

        override fun processFrame(webSocketImpl: WebSocketImpl, frame: Framedata) {
            if (frame is CloseFrame) received = frame
            super.processFrame(webSocketImpl, frame)
        }
    }

    fun start(id: Int, port: Int, @Suppress("UNUSED_PARAMETER") maxPayload: Int, serviceType: String, serviceName: String) {
        // maxPayload is enforced in server.ts (closes with 1009).
        val server = Server(id, port, serviceType, serviceName).apply {
            isReuseAddr = true
            connectionLostTimeout = 0 // the app runs its own heartbeat with ping()
        }
        servers[id] = server
        server.start()
    }

    fun stop(id: Int) {
        val server = servers[id] ?: return
        for ((connId, entry) in sockets.toList()) {
            if (entry.first == id) close(connId, 1001, "server stopped")
        }
        server.registration?.let { runCatching { nsd.unregisterService(it) } }
        // stop() waits for the server's threads: off the main thread.
        Thread {
            runCatching { server.stop(1000) }
            handler.post { forget(id) }
        }.start()
    }

    private fun forget(id: Int) {
        if (servers.remove(id) != null) emit(id, 0, "close")
    }

    fun send(conn: Int, text: String) {
        runCatching { sockets[conn]?.second?.send(text) }
    }

    fun close(conn: Int, code: Int, reason: String) {
        val (server, socket) = sockets.remove(conn) ?: return
        socket.close(code, reason)
        emit(server, conn, "close", reason, code)
    }

    fun ping(conn: Int) {
        runCatching { sockets[conn]?.second?.sendPing() }
    }

    fun terminate(conn: Int) {
        val (server, socket) = sockets.remove(conn) ?: return
        socket.closeConnection(1006, "")
        emit(server, conn, "close", "", 1006)
    }

    companion object {
        private const val TAG = "SvelteAppKit"
        private const val ADDRESS_IN_USE = 1 // the `error` code server.ts turns into EADDRINUSE

        /** This device's IPv4 addresses on its networks; loopback and link-local left out. */
        fun localAddresses(): List<String> =
            NetworkInterface.getNetworkInterfaces().toList()
                .filter { it.isUp && !it.isLoopback }
                .flatMap { it.inetAddresses.toList() }
                .filterIsInstance<Inet4Address>()
                .mapNotNull { it.hostAddress }
                .filter { !it.startsWith("169.254.") }
                .distinct()
    }
}
