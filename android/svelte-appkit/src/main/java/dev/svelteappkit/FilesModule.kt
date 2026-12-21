package dev.svelteappkit

import android.app.Activity
import android.content.Intent
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import org.json.JSONArray
import org.json.JSONObject
import android.util.Base64

/**
 * The built-in `files` native module (svelte-appkit/files): `pick({ types, maxBytes })` opens the
 * system's document picker and answers with the chosen file's `{ name, type, size, data }` (base64),
 * or null when the user cancels. The app forwards `onActivityResult` to [SvelteHost.onActivityResult].
 */
internal class FilesModule : NativeModule {
    override val name = "files"
    private var host: ModuleHost? = null
    private var busy = false

    override fun attach(host: ModuleHost) {
        this.host = host
    }

    override fun call(method: String, args: JSONArray, reply: ModuleReply) {
        if (method != "pick") return reply.reject("unknown-method", "the files module has no method \"$method\"")
        if (busy) return reply.reject("busy", "a file is already being picked")
        val host = host ?: return reply.reject("unavailable", "no activity")
        val activity = host.activity ?: return reply.reject("unavailable", "no activity")
        val options = args.optJSONObject(0) ?: JSONObject()
        val types = options.optJSONArray("types")?.let { a -> List(a.length()) { a.getString(it) } } ?: emptyList()
        val maxBytes = options.optLong("maxBytes", 50L * 1024 * 1024)
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
            .setType(if (types.size == 1) types[0] else "*/*")
        if (types.size > 1) intent.putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray())
        busy = true
        val started = host.startActivityForResult(intent) { resultCode, data ->
            busy = false
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) return@startActivityForResult reply.resolve(null)
            // Reading can be slow: off the main thread (the reply is posted back to it).
            Thread {
                try {
                    val resolver = activity.contentResolver
                    var fileName = "file"
                    var size = -1L
                    resolver.query(uri, null, null, null, null)?.use { c ->
                        if (c.moveToFirst()) {
                            c.getColumnIndex(OpenableColumns.DISPLAY_NAME).takeIf { it >= 0 }?.let { fileName = c.getString(it) }
                            c.getColumnIndex(OpenableColumns.SIZE).takeIf { it >= 0 && !c.isNull(it) }?.let { size = c.getLong(it) }
                        }
                    }
                    if (size > maxBytes) return@Thread reply.reject("too-large", "$fileName is $size bytes, over the limit of $maxBytes")
                    val bytes = resolver.openInputStream(uri)?.use { it.readBytes() }
                        ?: return@Thread reply.reject("read", "couldn't read $fileName")
                    if (bytes.size > maxBytes) return@Thread reply.reject("too-large", "$fileName is ${bytes.size} bytes, over the limit of $maxBytes")
                    val type = resolver.getType(uri)
                        ?: MimeTypeMap.getSingleton().getMimeTypeFromExtension(fileName.substringAfterLast('.', "").lowercase())
                        ?: "application/octet-stream"
                    reply.resolve(
                        JSONObject().put("name", fileName).put("type", type).put("size", bytes.size)
                            .put("data", Base64.encodeToString(bytes, Base64.NO_WRAP))
                    )
                } catch (e: Exception) {
                    reply.reject("read", e.message ?: "couldn't read the file")
                }
            }.start()
        }
        if (!started) {
            busy = false
            reply.reject("unavailable", "no app can pick files")
        }
    }
}
