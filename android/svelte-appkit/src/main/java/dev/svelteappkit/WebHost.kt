package dev.svelteappkit

import android.content.Context
import android.os.Handler
import android.util.Base64
import android.os.Looper
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Headers.Companion.toHeaders
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction

/**
 * The host side of js/src/web.ts (fetch, WebSocket, localStorage) on Android: OkHttp for HTTP and
 * WebSockets, SharedPreferences for storage. The Android counterpart of SvelteNativeCore/WebHost.swift.
 *
 * Only strings cross over. OkHttp calls back on its own threads; every call into JS (`__httpDone`,
 * `__wsEvent`, through [callJS]) is posted to the main thread.
 */
class WebHost(context: Context, private val callJS: (String) -> Unit) {
    private val handler = Handler(Looper.getMainLooper())
    private val client = OkHttpClient()
    private val prefs = context.getSharedPreferences("svelte-appkit.localStorage", Context.MODE_PRIVATE)
    private val sockets = mutableMapOf<Int, WebSocket>()

    private fun post(function: String, vararg args: Any) {
        val list = args.joinToString(", ") { if (it is String) JSONObject.quote(it) else it.toString() }
        handler.post { callJS("$function($list)") }
    }

    // ── HTTP ──

    /**
     * A response body that isn't valid UTF-8 goes to JS as base64 (the last argument of `__httpDone`),
     * so binary data survives the string bridge; so does a request body JS sent as base64.
     */
    fun http(id: Int, method: String, url: String, headers: String, body: String, bodyEncoding: String) {
        val request = try {
            val fields = JSONObject(headers).let { json -> json.keys().asSequence().associateWith { json.getString(it) } }
            val noBody = method == "GET" || method == "HEAD"
            Request.Builder()
                .url(url)
                .headers(fields.toHeaders())
                .method(
                    method,
                    when {
                        noBody -> null
                        bodyEncoding == "base64" -> Base64.decode(body, Base64.DEFAULT).toRequestBody(null)
                        else -> body.toRequestBody(null)
                    }
                )
                .build()
        } catch (e: IllegalArgumentException) {
            return post("__httpDone", id, 0, "{}", "", "invalid request: ${e.message}", "")
        }
        client.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                post("__httpDone", id, 0, "{}", "", e.message ?: e.javaClass.simpleName, "")
            }

            override fun onResponse(call: Call, response: Response) {
                response.use {
                    val fields = JSONObject()
                    for ((name, values) in it.headers.toMultimap()) fields.put(name, values.joinToString(", "))
                    val bytes = try {
                        it.body?.bytes() ?: ByteArray(0)
                    } catch (e: IOException) {
                        return post("__httpDone", id, 0, "{}", "", e.message ?: "body read failed", "")
                    }
                    val text = try {
                        Charsets.UTF_8.newDecoder()
                            .onMalformedInput(CodingErrorAction.REPORT)
                            .onUnmappableCharacter(CodingErrorAction.REPORT)
                            .decode(ByteBuffer.wrap(bytes)).toString()
                    } catch (e: CharacterCodingException) {
                        null
                    }
                    if (text != null) post("__httpDone", id, it.code, fields.toString(), text, "", "")
                    else post("__httpDone", id, it.code, fields.toString(), Base64.encodeToString(bytes, Base64.NO_WRAP), "", "base64")
                }
            }
        })
    }

    // ── WebSocket ──

    fun wsOpen(id: Int, url: String, protocols: String) {
        val request = try {
            val list = JSONArray(protocols).let { array -> List(array.length()) { array.getString(it) } }
            Request.Builder().url(url).apply {
                if (list.isNotEmpty()) header("Sec-WebSocket-Protocol", list.joinToString(", "))
            }.build()
        } catch (e: IllegalArgumentException) {
            post("__wsEvent", id, "error", "invalid WebSocket URL: $url", 0)
            return post("__wsEvent", id, "close", "", 1006)
        }
        sockets[id] = client.newWebSocket(request, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) = post("__wsEvent", id, "open", "", 0)

            override fun onMessage(webSocket: WebSocket, text: String) = post("__wsEvent", id, "message", text, 0)

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                webSocket.close(code, reason) // answer the server's close (no-op if we sent ours)
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                handler.post { sockets.remove(id) }
                post("__wsEvent", id, "close", reason, code)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                handler.post { sockets.remove(id) }
                post("__wsEvent", id, "error", t.message ?: t.javaClass.simpleName, 0)
                post("__wsEvent", id, "close", "", 1006)
            }
        })
    }

    fun wsSend(id: Int, text: String) {
        sockets[id]?.send(text)
    }

    fun wsClose(id: Int, code: Int, reason: String) {
        sockets[id]?.close(code, reason)
    }

    // ── localStorage ──

    fun storage(op: String, key: String, value: String): String? {
        when (op) {
            "get" -> return prefs.getString(key, null)
            "set" -> prefs.edit().putString(key, value).apply()
            "remove" -> prefs.edit().remove(key).apply()
            "clear" -> prefs.edit().clear().apply()
            "keys" -> return JSONArray(prefs.all.keys.sorted()).toString()
        }
        return null
    }
}
