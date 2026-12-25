package dev.svelteappkit

import android.view.WindowManager
import org.json.JSONArray

/**
 * The built-in `screen` native module (svelte-appkit/device): `keepAwake(on)` stops the screen from
 * dimming and locking while the app is in front (FLAG_KEEP_SCREEN_ON), e.g. while hosting a session.
 */
internal class ScreenModule : NativeModule {
    override val name = "screen"
    private var host: ModuleHost? = null

    override fun attach(host: ModuleHost) {
        this.host = host
    }

    override fun call(method: String, args: JSONArray, reply: ModuleReply) {
        when (method) {
            "keepAwake" -> {
                val window = host?.activity?.window ?: return reply.reject("unavailable", "no activity window")
                if (args.optBoolean(0, true)) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                reply.resolve()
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
            else -> reply.reject("unknown-method", "the screen module has no method \"$method\"")
        }
    }
}
