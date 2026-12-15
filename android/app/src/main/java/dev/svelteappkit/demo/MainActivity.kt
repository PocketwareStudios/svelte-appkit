package dev.svelteappkit.demo

import android.app.Activity
import android.os.Bundle
import android.view.ViewGroup
import android.view.Window
import android.view.WindowInsets
import java.io.File

/**
 * The Android host: a root [BoxLayout] that fills the window inside the system bars, the
 * [AndroidTree] that maps node ids to views, and the Svelte bundle (assets/app.js) in QuickJS.
 *
 * `adb shell am start -n dev.svelteappkit.demo/.MainActivity --ez selftest true` runs the
 * self-test instead (see android/run.sh); `--es server <url>` gives its network step a server.
 */
class MainActivity : Activity() {
    private lateinit var runtime: JSRuntime

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        val root = BoxLayout(this)
        root.setOnApplyWindowInsetsListener { view, insets ->
            val bars = insets.getInsets(
                WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout() or WindowInsets.Type.ime()
            )
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            WindowInsets.CONSUMED
        }
        setContentView(root, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        val tree = AndroidTree(this, root)
        runtime = JSRuntime(applicationContext, tree)
        tree.onEvent = { id, type, payload -> runtime.dispatch(id, type, payload) }
        val script = assets.open("app.js").bufferedReader().use { it.readText() }
        runtime.evaluate(script, "app.js")

        if (intent.getBooleanExtra("selftest", false)) {
            SelfTest(this, tree, runtime, File(filesDir, "selftest"), intent.getStringExtra("server")).run()
        }
    }
}
