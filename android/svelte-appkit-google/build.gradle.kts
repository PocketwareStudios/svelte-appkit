// Optional: "Sign in with Google" on Android (svelte-appkit/google), through Credential Manager.
// An app adds `implementation(project(":svelte-appkit-google"))` (or
// `dev.svelteappkit:svelte-appkit-google` through a composite build) and registers the module:
//   host.register(GoogleSignInModule(webClientId = "1234-abc.apps.googleusercontent.com"))
plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
}

group = "dev.svelteappkit"
version = "0.1.0"

android {
    namespace = "dev.svelteappkit.google"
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
    implementation(project(":svelte-appkit"))
    // Credential Manager, with Google Play services behind it, and Google's ID token credential.
    implementation("androidx.credentials:credentials:1.5.0")
    implementation("androidx.credentials:credentials-play-services-auth:1.5.0")
    implementation("com.google.android.libraries.identity.googleid:googleid:1.1.1")
}
