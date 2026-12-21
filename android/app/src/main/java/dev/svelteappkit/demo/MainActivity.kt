package dev.svelteappkit.demo

import android.app.Activity
import android.os.Bundle
import android.view.Window
import dev.svelteappkit.SvelteHost
import dev.svelteappkit.google.GoogleSignInModule
import java.io.File

/**
 * The Android demo: a [SvelteHost] showing the Svelte bundle (assets/app.js, copied by run.sh).
 *
 * `adb shell am start -n dev.svelteappkit.demo/.MainActivity --ez selftest true` runs the
 * self-test instead (see android/run.sh); `--es server <url>` gives its network step a server.
 * `--es googleClientId <web client ID>` turns on svelte-appkit/google (the self-test uses a dummy).
 */
class MainActivity : Activity() {
    private lateinit var host: SvelteHost

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        if (!host.onActivityResult(requestCode, resultCode, data)) super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        host = SvelteHost(this)
        setContentView(host.view)
        val selfTest = intent.getBooleanExtra("selftest", false)
        val googleClientId = intent.getStringExtra("googleClientId") ?: if (selfTest) "selftest.apps.googleusercontent.com" else null
        googleClientId?.let { host.register(GoogleSignInModule(webClientId = it)) }
        host.loadAsset("app.js")

        if (selfTest) {
            host.runSelfTest(File(filesDir, "selftest"), intent.getStringExtra("server"))
        }
    }
}
