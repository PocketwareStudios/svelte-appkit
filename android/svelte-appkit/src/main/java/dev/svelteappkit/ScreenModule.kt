package dev.svelteappkit

import android.content.pm.ActivityInfo
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import org.json.JSONArray
import org.json.JSONObject

/**
 * The built-in `screen` native module (svelte-appkit/device): `keepAwake(on)` stops the screen from
 * dimming and locking while the app is in front (FLAG_KEEP_SCREEN_ON), e.g. while hosting a session.
 */
internal class ScreenModule : NativeModule {
    override val name = "screen"
    private var host: ModuleHost? = null

    private var ownOrientation: Int? = null
    private var width = 0
    private var height = 0

    override fun attach(host: ModuleHost) {
        this.host = host
    }

    /** The app's view got this size (pixels): tells JS, in dp, when it changed. */
    fun sized(widthPx: Int, heightPx: Int) {
        val density = host?.activity?.resources?.displayMetrics?.density ?: return
        val w = Math.round(widthPx / density)
        val h = Math.round(heightPx / density)
        if (w == width && h == height) return
        width = w
        height = h
        host?.emit("size", size())
    }

    private fun size() = JSONObject().put("width", width).put("height", height)

    override fun call(method: String, args: JSONArray, reply: ModuleReply) {
        when (method) {
            "keepAwake" -> {
                val window = host?.activity?.window ?: return reply.reject("unavailable", "no activity window")
                if (args.optBoolean(0, true)) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                reply.resolve()
            }
            "size" -> reply.resolve(if (width > 0) size() else null)
            "setOrientation" -> {
                val activity = host?.activity ?: return reply.resolve(false)
                val own = ownOrientation ?: activity.requestedOrientation.also { ownOrientation = it }
                activity.requestedOrientation = when (args.optString(0, "default")) {
                    "any" -> ActivityInfo.SCREEN_ORIENTATION_USER
                    "portrait" -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                    "landscape" -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                    else -> own
                }
                reply.resolve(true)
            }
            "setFullscreen" -> {
                // A swipe from the edge shows the bars for a moment
                if (android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.R) return reply.resolve(false)
                val bars = host?.activity?.window?.insetsController ?: return reply.resolve(false)
                bars.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                if (args.optBoolean(0, true)) bars.hide(WindowInsets.Type.systemBars()) else bars.show(WindowInsets.Type.systemBars())
                reply.resolve(true)
            }
            "openUrl" -> {
                val uri = android.net.Uri.parse(args.optString(0, ""))
                if (uri.scheme?.lowercase() !in listOf("http", "https", "mailto")) return reply.reject("bad-url", "openUrl takes an http(s) or mailto: URL")
                val activity = host?.activity ?: return reply.reject("unavailable", "no activity")
                try {
                    activity.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, uri))
                    reply.resolve(true)
                } catch (e: android.content.ActivityNotFoundException) {
                    reply.resolve(false)
                }
            }
            "copyText" -> {
                val text = args.optString(0, null) ?: return reply.reject("bad-text", "copyText takes a string")
                val clipboard = host?.activity?.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as? android.content.ClipboardManager
                    ?: return reply.reject("unavailable", "no clipboard")
                clipboard.setPrimaryClip(android.content.ClipData.newPlainText("text", text))
                reply.resolve()
            }
            "readText" -> {
                // Android 10+ only lets the app in front read the clipboard: anything else answers null.
                val clipboard = host?.activity?.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as? android.content.ClipboardManager
                    ?: return reply.reject("unavailable", "no clipboard")
                val text = clipboard.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(host?.activity)?.toString()
                reply.resolve(text)
            }
            "shareText" -> {
                val text = args.optString(0, "")
                if (text.isEmpty()) return reply.reject("bad-text", "shareText takes a non-empty string")
                val activity = host?.activity ?: return reply.reject("unavailable", "no activity")
                val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(android.content.Intent.EXTRA_TEXT, text)
                }
                // The chooser has no result for a plain share: resolves once shown.
                activity.startActivity(android.content.Intent.createChooser(send, null))
                reply.resolve(true)
            }
            "setAppearance" -> {
                // Android 12+: the app's own night mode, arriving as a configuration change (the activity handles `uiMode`)
                val activity = host?.activity
                if (activity == null || android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.S) return reply.resolve(false)
                activity.getSystemService(android.app.UiModeManager::class.java).setApplicationNightMode(
                    when (args.optString(0, "system")) {
                        "dark" -> android.app.UiModeManager.MODE_NIGHT_YES
                        "light" -> android.app.UiModeManager.MODE_NIGHT_NO
                        else -> android.app.UiModeManager.MODE_NIGHT_AUTO
                    }
                )
                reply.resolve(true)
            }
            else -> reply.reject("unknown-method", "the screen module has no method \"$method\"")
        }
    }
}
