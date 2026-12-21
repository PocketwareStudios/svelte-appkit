package dev.svelteappkit

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.content.Context
import com.whl.quickjs.android.QuickJSLoader
import com.whl.quickjs.wrapper.JSCallFunction
import com.whl.quickjs.wrapper.QuickJSContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * Runs the Svelte bundle in QuickJS and gives it what a browser would: console, timers,
 * queueMicrotask, performance.now, plus the bridge to the native views (`__native.apply`) and the
 * primitives behind fetch, WebSocket and localStorage ([WebHost]) and the opt-in WebSocket server
 * ([ServerHost]) and service discovery ([BrowseHost]), and the registered native modules ([NativeModule]).
 *
 * The Android counterpart of SvelteNativeCore/JSRuntime.swift. Everything runs on the main thread.
 * Only numbers and strings cross the bridge: op batches and event payloads travel as JSON, and
 * the timers live in JS (Kotlin only schedules a wake-up).
 */
class JSRuntime(appContext: Context, private val tree: AndroidTree) {
    private val handler = Handler(Looper.getMainLooper())
    private val context: QuickJSContext
    private val web = WebHost(appContext) { call(it, "web.js") }
    private val server = ServerHost(appContext) { call(it, "server.js") }
    private val browse = BrowseHost(appContext) { call(it, "discovery.js") }
    internal val modules = ModuleRegistry { call(it, "modules.js") }

    init {
        QuickJSLoader.init()
        context = QuickJSContext.create()
        val global = context.globalObject
        global.setProperty("__nativeLog", JSCallFunction { args ->
            val level = args.getOrNull(0) as? String ?: "log"
            val line = args.getOrNull(1)?.toString() ?: ""
            when (level) {
                "warn" -> Log.w(TAG, line)
                "error" -> Log.e(TAG, line)
                else -> Log.i(TAG, line)
            }
            null
        })
        global.setProperty("__nativeNow", JSCallFunction { SystemClock.elapsedRealtimeNanos() / 1e6 })
        global.setProperty("__nativeSchedule", JSCallFunction { args ->
            val id = (args[0] as Number).toInt()
            val ms = (args[1] as Number).toLong().coerceAtLeast(0)
            handler.postDelayed({ call("__fireTimer($id)") }, ms)
            null
        })
        global.setProperty("__nativeApply", JSCallFunction { args ->
            try {
                tree.apply(JSONArray(args[0] as String))
            } catch (e: Exception) {
                Log.e(TAG, "apply failed", e)
            }
            null
        })
        // js/src/web.ts: numbers arrive as Integer or Double, hence the `Number` casts.
        fun Array<Any?>.str(i: Int) = getOrNull(i)?.toString() ?: ""
        fun Array<Any?>.int(i: Int) = (getOrNull(i) as? Number)?.toInt() ?: 0
        global.setProperty("__nativeHttp", JSCallFunction { a -> web.http(a.int(0), a.str(1), a.str(2), a.str(3), a.str(4), a.str(5)); null })
        global.setProperty("__nativeWsOpen", JSCallFunction { a -> web.wsOpen(a.int(0), a.str(1), a.str(2)); null })
        global.setProperty("__nativeWsSend", JSCallFunction { a -> web.wsSend(a.int(0), a.str(1)); null })
        global.setProperty("__nativeWsClose", JSCallFunction { a -> web.wsClose(a.int(0), a.int(1), a.str(2)); null })
        global.setProperty("__nativeStorage", JSCallFunction { a -> web.storage(a.str(0), a.str(1), a.str(2)) })
        // svelte-appkit/server (ServerHost)
        global.setProperty("__nativeServerStart", JSCallFunction { a -> server.start(a.int(0), a.int(1), a.int(2), a.str(3), a.str(4)); null })
        global.setProperty("__nativeServerStop", JSCallFunction { a -> server.stop(a.int(0)); null })
        global.setProperty("__nativeServerSend", JSCallFunction { a -> server.send(a.int(0), a.str(1)); null })
        global.setProperty("__nativeServerClose", JSCallFunction { a -> server.close(a.int(0), a.int(1), a.str(2)); null })
        global.setProperty("__nativeServerPing", JSCallFunction { a -> server.ping(a.int(0)); null })
        global.setProperty("__nativeServerTerminate", JSCallFunction { a -> server.terminate(a.int(0)); null })
        // svelte-appkit/discovery (BrowseHost)
        global.setProperty("__nativeBrowseStart", JSCallFunction { a -> browse.start(a.int(0), a.str(1)); null })
        global.setProperty("__nativeBrowseStop", JSCallFunction { a -> browse.stop(a.int(0)); null })
        // svelte-appkit/modules (Modules.kt)
        global.setProperty("__nativeModuleCall", JSCallFunction { a -> modules.call(a.int(0), a.str(1), a.str(2), a.str(3)); null })
        global.setProperty("__nativeModules", JSCallFunction { modules.names() })
        call(PRELUDE, "prelude.js")
    }

    fun evaluate(script: String, name: String) = call(script, name)

    /** Makes [module] callable from JS under its name (svelte-appkit/modules). */
    fun register(module: NativeModule) = modules.add(module)

    /**
     * Installs `__native.test(command, arg)` (answered by [driver]) and starts js/src/selftest.ts;
     * [server] is tools/test-server.mjs's address, for its network step.
     */
    fun startSelfTest(server: String?, driver: (String, Any?) -> Any?) {
        context.globalObject.setProperty("__nativeTest", JSCallFunction { args ->
            try {
                driver(args[0] as String, args.getOrNull(1))
            } catch (e: Exception) {
                Log.e(TAG, "self-test command ${args[0]} failed", e)
                null
            }
        })
        register(SelfTestModule()) // the modules step's round trips
        val options = JSONObject().put("platform", "android").apply { if (server != null) put("server", server) }
        call("__native.test = (command, arg) => __nativeTest(command, arg); __runSelfTest($options);")
    }

    /** `__dispatch(id, type, payload)`: an event from a native view. */
    fun dispatch(id: Int, type: String, payload: Map<String, Any?> = emptyMap()) {
        call("__dispatch($id, ${JSONObject.quote(type)}, ${JSONObject(payload)})")
    }

    /** Evaluates JS; QuickJS runs the pending jobs (promise reactions, so Svelte's flush) afterwards. */
    private fun call(script: String, name: String = "event.js") {
        try {
            context.evaluate(script, name)
        } catch (e: Exception) {
            Log.e(TAG, "[js] ${e.message}")
        }
    }

    companion object {
        private const val TAG = "SvelteNative"

        private val PRELUDE = """
            // No `window`, as in JavaScriptCore on Apple: code that tests `typeof window` for a browser
            // (and then uses addEventListener, document, …) must not think it is in one.
            const fmt = (v) => typeof v === 'string' ? v : (() => { try { return JSON.stringify(v); } catch { return String(v); } })();
            globalThis.console = {};
            for (const level of ['log', 'info', 'debug', 'warn', 'error'])
              console[level] = (...args) => __nativeLog(level, args.map(fmt).join(' '));
            globalThis.performance = { now: () => __nativeNow() };
            const timers = new Map();
            let nextTimer = 1;
            const setTimer = (fn, ms, args, repeat) => {
              const id = nextTimer++;
              ms = Number(ms) || 0;
              timers.set(id, { fn, ms, args, repeat });
              __nativeSchedule(id, ms);
              return id;
            };
            globalThis.setTimeout = (fn, ms, ...args) => setTimer(fn, ms, args, false);
            globalThis.setInterval = (fn, ms, ...args) => setTimer(fn, ms, args, true);
            globalThis.clearTimeout = globalThis.clearInterval = (id) => { timers.delete(id); };
            globalThis.__fireTimer = (id) => {
              const t = timers.get(id);
              if (!t) return;
              if (t.repeat) __nativeSchedule(id, t.ms); else timers.delete(id);
              t.fn(...t.args);
            };
            globalThis.queueMicrotask ??= (fn) => { Promise.resolve().then(fn); };
            globalThis.requestAnimationFrame ??= (fn) => setTimeout(() => fn(performance.now()), 16);
            globalThis.cancelAnimationFrame ??= (id) => clearTimeout(id);
            globalThis.__native = {
              apply: (ops) => __nativeApply(JSON.stringify(ops)),
              http: __nativeHttp, wsOpen: __nativeWsOpen, wsSend: __nativeWsSend, wsClose: __nativeWsClose,
              storage: __nativeStorage,
              serverStart: __nativeServerStart, serverStop: __nativeServerStop, serverSend: __nativeServerSend,
              serverClose: __nativeServerClose, serverPing: __nativeServerPing, serverTerminate: __nativeServerTerminate,
              browseStart: __nativeBrowseStart, browseStop: __nativeBrowseStop,
              moduleCall: __nativeModuleCall, modules: __nativeModules,
            };
        """.trimIndent()
    }
}
