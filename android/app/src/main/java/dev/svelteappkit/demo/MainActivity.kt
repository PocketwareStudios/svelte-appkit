package dev.svelteappkit.demo

import android.app.Activity
import android.os.Bundle
import android.view.Window
import dev.svelteappkit.SvelteHost
import java.io.File

/**
 * The Android demo: a [SvelteHost] showing the Svelte bundle (assets/app.js, copied by run.sh).
 *
 * `adb shell am start -n dev.svelteappkit.demo/.MainActivity --ez selftest true` runs the
 * self-test instead (see android/run.sh); `--es server <url>` gives its network step a server.
 */
class MainActivity : Activity() {
    private lateinit var host: SvelteHost

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        host = SvelteHost(this)
        setContentView(host.view)
        host.loadAsset("app.js")

        if (intent.getBooleanExtra("selftest", false)) {
            host.runSelfTest(File(filesDir, "selftest"), intent.getStringExtra("server"))
        }
    }
}
