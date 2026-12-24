package dev.svelteappkit

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.webkit.JavascriptInterface
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import org.json.JSONObject

/**
 * The `webview` element: an android.webkit.WebView. Attributes: `src` (a URL), `html` (a page, with
 * `baseUrl` for its relative links), `command` (from `postToWebView` / `evaluateInWebView`). Events:
 * `load`, `error` (`message`) and `message` (`data`: a string the page sent with
 * `window.appkit.postMessage(string)`). The counterpart of SvelteNativeCore/NodeWebView.swift.
 */
@SuppressLint("SetJavaScriptEnabled", "ViewConstructor")
class NodeWebView(context: Context) : WebView(context) {
    var onEvent: ((type: String, payload: Map<String, Any?>) -> Unit)? = null
    private var baseUrl: String? = null
    private var lastCommand = 0
    private val main = Handler(Looper.getMainLooper())

    init {
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        // Not a bridge for arbitrary pages: it only hands strings to the app, and the app decides.
        addJavascriptInterface(object {
            @JavascriptInterface
            fun postMessage(data: String) {
                main.post { onEvent?.invoke("message", mapOf("data" to data)) }
            }
        }, "appkit")
        webViewClient = object : WebViewClient() {
            override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {}
            override fun onPageFinished(view: WebView?, url: String?) {
                onEvent?.invoke("load", emptyMap())
            }
            override fun onReceivedError(view: WebView?, request: WebResourceRequest?, error: WebResourceError?) {
                if (request?.isForMainFrame == true) onEvent?.invoke("error", mapOf("message" to (error?.description?.toString() ?: "load failed")))
            }
        }
    }

    fun setAttribute(name: String, value: String?) {
        when (name) {
            "src" -> if (!value.isNullOrEmpty()) loadUrl(value)
            "html" -> if (value != null) loadDataWithBaseURL(baseUrl, value, "text/html", "utf-8", null)
            "baseUrl" -> baseUrl = value
            "command" -> run(value)
        }
    }

    /** `{ seq, type: 'post' | 'eval', data | js }`: each command has its own `seq`. */
    private fun run(json: String?) {
        if (json == null) return
        val command = try { JSONObject(json) } catch (e: Exception) { return }
        val seq = command.optInt("seq")
        if (seq == lastCommand) return
        lastCommand = seq
        when (command.optString("type")) {
            "post" -> evaluateJavascript(
                "window.dispatchEvent(new MessageEvent('message', { data: ${JSONObject.quote(command.optString("data"))} }))", null
            )
            "eval" -> evaluateJavascript(command.optString("js"), null)
        }
    }
}
