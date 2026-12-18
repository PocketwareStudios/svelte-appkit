package dev.svelteappkit.google

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.CancellationSignal
import android.util.Base64
import androidx.credentials.CredentialManager
import androidx.credentials.CredentialManagerCallback
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetCredentialResponse
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.GetCredentialProviderConfigurationException
import androidx.credentials.exceptions.GetCredentialUnsupportedException
import androidx.credentials.exceptions.NoCredentialException
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import com.google.android.libraries.identity.googleid.GoogleIdTokenParsingException
import dev.svelteappkit.ModuleHost
import dev.svelteappkit.ModuleReply
import dev.svelteappkit.NativeModule
import org.json.JSONArray
import org.json.JSONObject

/**
 * "Sign in with Google" on Android: the native side of `svelte-appkit/google`, through Credential
 * Manager's Sign in with Google sheet (Google Play services). The counterpart of
 * GoogleSignInModule.swift, with the same result: `{ idToken, user }`.
 *
 *     host.register(GoogleSignInModule(webClientId = "1234-abc.apps.googleusercontent.com"))
 *
 * [webClientId] is a **Web application** OAuth client: the ID token's audience, so the backend
 * must accept it. Google also needs an **Android** client in the same Cloud project, with the app's
 * package name and signing certificate's SHA-1, or the sheet answers with an error.
 *
 * Differences with Apple: no access or refresh token (Credential Manager only authenticates), so
 * `scopes`, `loginHint` and `ephemeral` are ignored; `nonce` and `hd` are passed on.
 *
 * Errors (NativeModuleError.code): cancelled, busy, network (no internet: Google's sheet reports a
 * failed account check as a cancel, so a "cancel" while offline becomes this), no-account (no Google
 * account to offer), unavailable (no Google Play services / Credential Manager provider), google
 * (anything else).
 */
class GoogleSignInModule(private val webClientId: String) : NativeModule {
    override val name = "google"
    private var host: ModuleHost? = null
    private var pending: CancellationSignal? = null
    private var pendingReply: ModuleReply? = null

    override fun attach(host: ModuleHost) {
        this.host = host
    }

    override fun call(method: String, args: JSONArray, reply: ModuleReply) {
        when (method) {
            "signIn" -> signIn(args.optJSONObject(0) ?: JSONObject(), reply)
            "cancel" -> {
                // Credential Manager may not call back when cancelled (or when Google's own screens,
                // such as "add an account", are up), so answer the open call here.
                pending?.cancel()
                pending = null
                pendingReply?.reject("cancelled", "sign-in cancelled")
                pendingReply = null
                reply.resolve()
            }
            else -> reply.reject("unknown-method", "google has no method \"$method\"")
        }
    }

    private fun signIn(options: JSONObject, reply: ModuleReply) {
        if (pending != null) return reply.reject("busy", "a Google sign-in is already open")
        val activity = host?.activity ?: return reply.reject("unavailable", "no activity to show the sign-in sheet from")
        if (webClientId.isEmpty()) return reply.reject("config", "no web client ID")
        if (!online(activity)) return reply.reject("network", NO_NETWORK)

        val option = GetSignInWithGoogleOption.Builder(webClientId).apply {
            options.optString("nonce").takeIf { it.isNotEmpty() }?.let { setNonce(it) }
            options.optString("hd").takeIf { it.isNotEmpty() }?.let { setHostedDomainFilter(it) }
        }.build()
        val request = GetCredentialRequest.Builder().addCredentialOption(option).build()
        val signal = CancellationSignal()
        pending = signal
        pendingReply = reply

        CredentialManager.create(activity).getCredentialAsync(
            activity, request, signal, activity.mainExecutor,
            object : CredentialManagerCallback<GetCredentialResponse, GetCredentialException> {
                override fun onResult(result: GetCredentialResponse) {
                    if (pending !== signal) return // cancelled
                    pending = null
                    pendingReply = null
                    val credential = result.credential
                    if (credential !is CustomCredential || credential.type != GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL) {
                        return reply.reject("google", "unexpected credential: ${credential.type}")
                    }
                    try {
                        val google = GoogleIdTokenCredential.createFrom(credential.data)
                        reply.resolve(JSONObject().put("idToken", google.idToken).put("user", user(google)))
                    } catch (e: GoogleIdTokenParsingException) {
                        reply.reject("google", "can't read the ID token: ${e.message}")
                    }
                }

                override fun onError(e: GetCredentialException) {
                    if (pending !== signal) return // cancelled
                    pending = null
                    pendingReply = null
                    val code = when (e) {
                        is GetCredentialCancellationException -> "cancelled"
                        is NoCredentialException -> "no-account"
                        is GetCredentialProviderConfigurationException, is GetCredentialUnsupportedException -> "unavailable"
                        else -> "google"
                    }
                    // Offline, Google's sheet still lists the accounts, then fails to re-check the
                    // chosen one ("[16] Account reauth failed") and answers with a cancellation.
                    if ((code == "cancelled" || code == "google") && !online(activity)) {
                        return reply.reject("network", NO_NETWORK)
                    }
                    reply.reject(code, e.message ?: e.type)
                }
            },
        )
    }

    /** Whether the device has a network that reaches the internet (validated by Android). */
    private fun online(context: Context): Boolean {
        val connectivity = context.getSystemService(ConnectivityManager::class.java) ?: return true
        val caps = connectivity.getNetworkCapabilities(connectivity.activeNetwork) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
    }

    /** What Apple's module returns: `id` is the token's `sub`, the rest from the credential. */
    private fun user(google: GoogleIdTokenCredential): JSONObject {
        val claims = claims(google.idToken)
        return JSONObject().apply {
            put("id", claims.optString("sub", google.id))
            put("email", claims.optString("email", google.id))
            if (claims.has("email_verified")) put("emailVerified", claims.optBoolean("email_verified"))
            google.displayName?.let { put("name", it) }
            google.givenName?.let { put("givenName", it) }
            google.familyName?.let { put("familyName", it) }
            google.profilePictureUri?.let { put("picture", it.toString()) }
        }
    }

    private companion object {
        const val NO_NETWORK = "No internet connection: Sign in with Google needs one."
    }

    /** The ID token's claims, unverified (the backend verifies it). */
    private fun claims(idToken: String): JSONObject = try {
        val payload = idToken.split(".")[1]
        JSONObject(String(Base64.decode(payload, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP)))
    } catch (e: Exception) {
        JSONObject()
    }
}
