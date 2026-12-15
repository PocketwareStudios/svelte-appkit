plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "dev.svelteappkit.demo"
    compileSdk = 36

    defaultConfig {
        applicationId = "dev.svelteappkit.demo"
        minSdk = 28
        targetSdk = 36
        versionCode = 1
        versionName = "0.1"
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
}
