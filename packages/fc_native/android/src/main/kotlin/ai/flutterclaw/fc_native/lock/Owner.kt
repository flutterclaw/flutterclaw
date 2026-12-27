package ai.flutterclaw.fc_native.lock

import ai.flutterclaw.fc_native.NativeLockKind
import ai.flutterclaw.fc_native.NativeUnlock
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.engine.ActivityCalls
import ai.flutterclaw.fc_native.engine.UiState
import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK
import android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import androidx.activity.result.contract.ActivityResultContracts.StartActivityForResult
import androidx.annotation.RequiresApi
import kotlin.coroutines.resume
import kotlinx.coroutines.suspendCancellableCoroutine

/**
 * Recognizes the owner of the phone, always with the code of the screen lock as the way out.
 *
 * Before Android 10 the page of the system that asks for the code does it, which also takes a
 * fingerprint. The prompt for biometrics has no such way out there.
 */
internal class Owner(
    private val context: Context,
    private val ui: UiState,
    private val calls: ActivityCalls,
) {
    private val keyguard = context.getSystemService(KeyguardManager::class.java)

    fun kind(): NativeLockKind = when {
        !keyguard.isDeviceSecure -> NativeLockKind.NONE
        !hasBiometrics() -> NativeLockKind.CODE
        else -> SENSORS.filterKeys(context.packageManager::hasSystemFeature).values.singleOrNull()
            ?: NativeLockKind.OTHER
    }

    /** Whether the user has set one up that apps may use. */
    private fun hasBiometrics(): Boolean {
        if (Build.VERSION.SDK_INT < 29) return false
        val manager = context.getSystemService(BiometricManager::class.java) ?: return false
        val answer = if (Build.VERSION.SDK_INT >= 30) {
            manager.canAuthenticate(BIOMETRIC_WEAK)
        } else {
            @Suppress("DEPRECATION")
            manager.canAuthenticate()
        }
        return answer == BiometricManager.BIOMETRIC_SUCCESS
    }

    suspend fun unlock(title: String, reason: String): NativeUnlock {
        val activity = ui.activity
        if (activity == null || !ui.isForeground) throw Failures.background("The app is not on screen")
        if (!keyguard.isDeviceSecure) return NativeUnlock.NO_LOCK
        val prompted = if (Build.VERSION.SDK_INT >= 29 && hasPrompt()) prompt(activity, title, reason) else null
        val answer = prompted ?: page(title, reason)
        // It may have been removed while the question was there.
        return if (answer != NativeUnlock.YES && !keyguard.isDeviceSecure) NativeUnlock.NO_LOCK else answer
    }

    /** On Android 10 it cannot ask for the code alone. */
    private fun hasPrompt() = Build.VERSION.SDK_INT >= 30 || hasBiometrics()

    /** Null when a sensor does not work, which says nothing about the person. */
    @RequiresApi(29)
    private suspend fun prompt(activity: Activity, title: String, reason: String): NativeUnlock? =
        suspendCancellableCoroutine { asking ->
            val signal = CancellationSignal()
            asking.invokeOnCancellation { signal.cancel() }
            val builder = BiometricPrompt.Builder(activity)
                .setTitle(title)
                .setDescription(reason)
                // A face that was recognized is enough.
                .setConfirmationRequired(false)
            if (Build.VERSION.SDK_INT >= 30) {
                builder.setAllowedAuthenticators(BIOMETRIC_WEAK or DEVICE_CREDENTIAL)
            } else {
                @Suppress("DEPRECATION")
                builder.setDeviceCredentialAllowed(true)
            }
            val answers = object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) =
                    answer(NativeUnlock.YES)

                override fun onAuthenticationError(code: Int, message: CharSequence?) = answer(meaning(code))

                private fun answer(answer: NativeUnlock?) {
                    if (asking.isActive) asking.resume(answer)
                }
            }
            builder.build().authenticate(signal, activity.mainExecutor, answers)
        }

    private suspend fun page(title: String, reason: String): NativeUnlock {
        @Suppress("DEPRECATION")
        val intent = keyguard.createConfirmDeviceCredentialIntent(title, reason) ?: return NativeUnlock.NO_LOCK
        val result = calls.start("unlock", StartActivityForResult(), intent)
        return if (result?.resultCode == Activity.RESULT_OK) NativeUnlock.YES else NativeUnlock.CANCELLED
    }

    internal companion object {
        private val SENSORS = mapOf(
            PackageManager.FEATURE_FINGERPRINT to NativeLockKind.TOUCH,
            PackageManager.FEATURE_FACE to NativeLockKind.FACE,
            PackageManager.FEATURE_IRIS to NativeLockKind.OTHER,
        )

        /** What an error of the prompt says about the person, or null for nothing. */
        fun meaning(code: Int): NativeUnlock? = when (code) {
            BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED,
            BiometricPrompt.BIOMETRIC_ERROR_CANCELED,
            BiometricPrompt.BIOMETRIC_ERROR_TIMEOUT,
            -> NativeUnlock.CANCELLED

            BiometricPrompt.BIOMETRIC_ERROR_NO_DEVICE_CREDENTIAL -> NativeUnlock.NO_LOCK
            BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT,
            BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT_PERMANENT,
            -> NativeUnlock.REFUSED

            else -> null
        }
    }
}
