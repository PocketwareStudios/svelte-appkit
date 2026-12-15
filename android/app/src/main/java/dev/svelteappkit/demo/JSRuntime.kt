package dev.svelteappkit.demo

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import com.whl.quickjs.android.QuickJSLoader
import com.whl.quickjs.wrapper.JSCallFunction
import com.whl.quickjs.wrapper.QuickJSContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * Runs the Svelte bundle in QuickJS and gives it what a browser would: console, timers,
 * queueMicrotask, performance.now, plus the bridge to the native views (`__native.apply`).
 *
 * The Android counterpart of SvelteNativeCore/JSRuntime.swift. Everything runs on the main thread.
 * Only numbers and strings cross the bridge: op batches and event payloads travel as JSON, and
 * the timers live in JS (Kotlin only schedules a wake-up).
 */
class JSRuntime(private val tree: AndroidTree) {
    private val handler = Handler(Looper.getMainLooper())
    private val context: QuickJSContext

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
        call(PRELUDE, "prelude.js")
    }

    fun evaluate(script: String, name: String) = call(script, name)

    /** Installs `__native.test(command, arg)` (answered by [driver]) and starts js/src/selftest.ts. */
    fun startSelfTest(driver: (String, Any?) -> Any?) {
        context.globalObject.setProperty("__nativeTest", JSCallFunction { args ->
            try {
                driver(args[0] as String, args.getOrNull(1))
            } catch (e: Exception) {
                Log.e(TAG, "self-test command ${args[0]} failed", e)
                null
            }
        })
        call("__native.test = (command, arg) => __nativeTest(command, arg); __runSelfTest();")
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
            globalThis.window = globalThis;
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
            globalThis.__native = { apply: (ops) => __nativeApply(JSON.stringify(ops)) };
        """.trimIndent()
    }
}
