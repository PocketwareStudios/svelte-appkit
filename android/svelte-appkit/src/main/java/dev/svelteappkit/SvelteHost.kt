package dev.svelteappkit

import android.app.Activity
import android.view.ViewGroup
import android.view.WindowInsets
import android.widget.FrameLayout
import java.io.File

/**
 * Runs a svelte-appkit bundle (the script built by the `svelte-appkit/vite` plugin) and shows it in
 * Android views. Put [view] on screen, then load the script:
 *
 *     val host = SvelteHost(this)
 *     setContentView(host.view)
 *     host.loadAsset("app.js")
 *
 * The root `box` fills [view], so `grow` can use the height; `overlay` panels are added to [view] above it. With [fitSystemWindows], [view] pads
 * itself by the system bars, display cutout and keyboard.
 */
class SvelteHost(private val activity: Activity, fitSystemWindows: Boolean = true) {
    val view: ViewGroup
    private val tree: AndroidTree
    private val runtime: JSRuntime

    init {
        val root = BoxLayout(activity)
        root.layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        if (fitSystemWindows) {
            root.setOnApplyWindowInsetsListener { v, insets ->
                val bars = insets.getInsets(
                    WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout() or WindowInsets.Type.ime()
                )
                v.setPadding(bars.left, bars.top, bars.right, bars.bottom)
                WindowInsets.CONSUMED
            }
        }
        // The root box, with room above it for the `overlay` panels (menus, drawers)
        val frame = FrameLayout(activity)
        frame.layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        frame.addView(root)
        view = frame
        tree = AndroidTree(activity, root)
        runtime = JSRuntime(activity.applicationContext, tree)
        runtime.modules.activity = activity
        val screen = ScreenModule()
        runtime.register(screen) // svelte-appkit/device
        // Posted: JS must not change the views in the middle of their layout
        frame.addOnLayoutChangeListener { v, _, _, _, _, _, _, _, _ -> v.post { screen.sized(v.width, v.height) } }
        runtime.register(FilesModule()) // svelte-appkit/files
        runtime.register(BackgroundModule()) // svelte-appkit/device keepRunning
        tree.onEvent = { id, type, payload -> runtime.dispatch(id, type, payload) }
    }

    /** Forward the activity's `onActivityResult` here: the files module's picker answers through it. True if it was one of ours. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?): Boolean =
        runtime.modules.onActivityResult(requestCode, resultCode, data)

    /** Makes a native module callable from JS (svelte-appkit/modules). Before or after [load]. */
    fun register(module: NativeModule) = runtime.register(module)

    /** Evaluates the bundle: it mounts the app and builds the views. */
    fun load(script: String, name: String = "app.js") = runtime.evaluate(script, name)

    /** [load]s a script from the app's assets. */
    fun loadAsset(path: String = "app.js") =
        load(activity.assets.open(path).bufferedReader().use { it.readText() }, path)

    /**
     * Runs the bundle's self-test (`__runSelfTest`, see the repo's js/src/selftest.ts) with the real
     * controls, writes its snapshots and `tree.txt` to [dir], then closes the activity. [server] is
     * tools/test-server.mjs's address, for the network step.
     */
    fun runSelfTest(dir: File, server: String?) = SelfTest(activity, tree, runtime, dir, server).run()
}
