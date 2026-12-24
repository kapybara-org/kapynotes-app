package com.kapybara.kapynotes

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.os.CancellationSignal
import androidx.core.content.ContextCompat
import androidx.credentials.CredentialManager
import androidx.credentials.CredentialManagerCallback
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetCredentialResponse
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.NoCredentialException
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import com.google.android.libraries.identity.googleid.GoogleIdTokenParsingException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Backs the `kapynotes/google_sign_in` channel (lib/sync/sign_in/google_sign_in.dart):
 * `signIn` takes `{serverClientId, nonce}` and shows Credential Manager's
 * Sign in with Google sheet, answering the ID token Google signed for
 * [serverClientId] with the hashed nonce in it. Closing the sheet answers the
 * error `cancelled`, and a phone with no Google account to choose
 * `no-credential`. Nothing is kept here: the token goes straight to Dart,
 * and from there to the server.
 */
object GoogleSignIn {
    private const val CHANNEL = "kapynotes/google_sign_in"

    fun register(messenger: BinaryMessenger, activity: Activity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "signIn" -> {
                    val serverClientId = call.argument<String>("serverClientId")
                    val nonce = call.argument<String>("nonce")
                    if (serverClientId.isNullOrEmpty() || nonce.isNullOrEmpty()) {
                        result.error("failed", "no client or nonce", null)
                    } else {
                        signIn(activity, serverClientId, nonce, result)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun signIn(
        activity: Activity,
        serverClientId: String,
        nonce: String,
        result: MethodChannel.Result,
    ) {
        val option = GetSignInWithGoogleOption.Builder(serverClientId)
            .setNonce(nonce)
            .build()
        val request = GetCredentialRequest.Builder()
            .addCredentialOption(option)
            .build()
        CredentialManager.create(activity).getCredentialAsync(
            activity,
            request,
            CancellationSignal(),
            ContextCompat.getMainExecutor(activity),
            object : CredentialManagerCallback<GetCredentialResponse, GetCredentialException> {
                override fun onResult(response: GetCredentialResponse) {
                    val credential = response.credential
                    if (credential !is CustomCredential) {
                        result.error("failed", "not a Google credential", null)
                        return
                    }
                    try {
                        result.success(GoogleIdTokenCredential.createFrom(credential.data).idToken)
                    } catch (error: GoogleIdTokenParsingException) {
                        result.error("failed", "not a Google credential", null)
                    }
                }

                override fun onError(e: GetCredentialException) {
                    val code = when (e) {
                        is GetCredentialCancellationException -> "cancelled"
                        is NoCredentialException -> "no-credential"
                        else -> "failed"
                    }
                    result.error(code, null, null)
                }
            },
        )
    }
}

/**
 * Where Apple's sign-in comes back to on Android
 * (`kapynotes://sign-in?handoff=…&state=…`, from our server). The page runs
 * in a browser tab over the app, so this hands the answer to the app that's
 * already open, closing the tab on the way, and goes. app_links passes it to
 * Dart, which gives it only to the sign-in waiting with the same state.
 */
class SignInRedirectActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val answer = intent?.data
        if (answer != null && answer.scheme == "kapynotes" && answer.host == "sign-in") {
            startActivity(
                Intent(this, MainActivity::class.java)
                    .setAction(Intent.ACTION_VIEW)
                    .setData(answer)
                    .addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP,
                    ),
            )
        }
        finish()
    }
}
