package dev.svelteappkit

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject

/**
 * A native module: a named set of methods that JS calls through `svelte-appkit/modules`, and the
 * events it sends back. The Android counterpart of SvelteNativeCore/Modules.swift. Register it on
 * the host:
 *
 *     host.register(MyModule())
 *
 * Arguments arrive as a [JSONArray]; results and event payloads are JSON values (JSONObject,
 * JSONArray, String, Number, Boolean, Map, List or null). Everything runs on the main thread.
 */
interface NativeModule {
    /** The name JS calls it by, e.g. "google". */
    val name: String

    /** Called once, when registered: keep [host] to send events or to reach the activity. */
    fun attach(host: ModuleHost) {}

    /** Handles one call. Answer exactly once, now or later, with [reply]. */
    fun call(method: String, args: JSONArray, reply: ModuleReply)
}

/** The answer to one call: resolves or rejects the JS promise. Calling it twice does nothing. */
class ModuleReply internal constructor(private var send: ((Boolean, Any?) -> Unit)?) {
    /** Resolves the promise with a JSON value (null = undefined). */
    fun resolve(value: Any? = null) {
        send?.invoke(true, value)
        send = null
    }

    /** Rejects the promise with a `NativeModuleError` whose `code` JS can test, e.g. "cancelled". */
    fun reject(code: String, message: String) {
        send?.invoke(false, JSONObject().put("code", code).put("message", message))
        send = null
    }
}

/** What a module gets from the runtime. */
class ModuleHost internal constructor(private val registry: ModuleRegistry, val module: String) {
    /** Sends [event] to the module's `onNativeEvent(module, event, …)` listeners in JS. */
    fun emit(event: String, payload: Any? = null) = registry.event(module, event, payload)

    /** The activity the app runs in, to start intents or show dialogs from. */
    val activity: Activity? get() = registry.activity

    /**
     * Starts [intent] and calls [onResult] with the result code and data when the activity answers
     * (the app forwards `onActivityResult` to [SvelteHost.onActivityResult]). False if it can't start.
     */
    fun startActivityForResult(intent: Intent, onResult: (resultCode: Int, data: Intent?) -> Unit): Boolean =
        registry.startActivityForResult(intent, onResult)
}

/**
 * The registry behind `__native.moduleCall` / `__native.modules`:
 *   JS → native: moduleCall(callId, module, method, argsJSON), modules() → JSON array of names
 *   native → JS: __moduleReply(callId, ok, json), __moduleEvent(module, event, json)
 */
internal class ModuleRegistry(private val evaluate: (String) -> Unit) {
    private val handler = Handler(Looper.getMainLooper())
    private val modules = mutableMapOf<String, NativeModule>()
    var activity: Activity? = null
    private val resultHandlers = mutableMapOf<Int, (Int, Intent?) -> Unit>()
    private var nextRequestCode = 0x5A00

    fun startActivityForResult(intent: Intent, onResult: (Int, Intent?) -> Unit): Boolean {
        val activity = activity ?: return false
        val code = nextRequestCode++.also { if (nextRequestCode > 0x5AFF) nextRequestCode = 0x5A00 }
        resultHandlers[code] = onResult
        return try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, code)
            true
        } catch (e: ActivityNotFoundException) {
            resultHandlers.remove(code)
            false
        }
    }

    /** True if the result was for a module. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        val handler = resultHandlers.remove(requestCode) ?: return false
        handler(resultCode, data)
        return true
    }

    fun add(module: NativeModule) {
        modules[module.name] = module
        module.attach(ModuleHost(this, module.name))
    }

    fun names(): String = JSONArray(modules.keys.sorted()).toString()

    fun call(id: Int, name: String, method: String, argsJSON: String) {
        val reply = ModuleReply { ok, value ->
            // Always answer on a later turn of the main loop, as on Apple.
            handler.post { evaluate("__moduleReply($id, $ok, ${JSONObject.quote(json(value))})") }
        }
        val module = modules[name] ?: return reply.reject("unknown-module", "no native module named \"$name\" on this host")
        val args = try {
            JSONArray(argsJSON)
        } catch (e: Exception) {
            JSONArray()
        }
        try {
            module.call(method, args, reply)
        } catch (e: Exception) {
            reply.reject("crashed", "$name.$method threw: ${e.message}")
        }
    }

    fun event(module: String, event: String, payload: Any?) {
        evaluate("__moduleEvent(${JSONObject.quote(module)}, ${JSONObject.quote(event)}, ${JSONObject.quote(json(payload))})")
    }

    companion object {
        /** JSON text for a JSON value ("null" for null). */
        fun json(value: Any?): String {
            if (value == null || value == JSONObject.NULL) return "null"
            val text = JSONArray().put(JSONObject.wrap(value)).toString()
            return text.substring(1, text.length - 1)
        }

        /** A JSON array element as a plain value: JSONObject.NULL becomes null. */
        fun value(args: JSONArray, i: Int): Any? = args.opt(i).takeUnless { it == JSONObject.NULL }
    }
}

/** The self-test's modules step: echo(value), emit(event, payload), fail(code). See Modules.swift. */
internal class SelfTestModule : NativeModule {
    override val name = "selftest"
    private var host: ModuleHost? = null

    override fun attach(host: ModuleHost) {
        this.host = host
    }

    override fun call(method: String, args: JSONArray, reply: ModuleReply) {
        when (method) {
            "echo" -> reply.resolve(ModuleRegistry.value(args, 0))
            "emit" -> {
                host?.emit(args.optString(0), ModuleRegistry.value(args, 1))
                reply.resolve()
            }
            "fail" -> reply.reject(args.optString(0, "failed"), "failed on purpose")
            else -> reply.reject("unknown-method", "selftest has no method \"$method\"")
        }
    }
}
