// The svelte-appkit Android library: SvelteHost, the QuickJS runtime, the Android views and networking.
// An app outside this repo can use it through a composite build, in its settings.gradle.kts:
//   includeBuild("path/to/svelte-appkit/android")
// and then `implementation("dev.svelteappkit:svelte-appkit")`.
plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
}

group = "dev.svelteappkit"
version = "0.1.0"

android {
    namespace = "dev.svelteappkit"
    compileSdk = 36

    defaultConfig {
        minSdk = 28
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) }
}

dependencies {
    // QuickJS with prebuilt native libraries: https://github.com/HarlonWang/quickjs-wrapper
    implementation("wang.harlon.quickjs:wrapper-android:3.2.0")
    // fetch and WebSocket (WebHost.kt)
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    // svelte-appkit/server (ServerHost.kt): https://github.com/TooTallNate/Java-WebSocket
    implementation("org.java-websocket:Java-WebSocket:1.6.0")
}
