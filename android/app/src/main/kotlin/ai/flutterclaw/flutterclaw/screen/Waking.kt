package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.os.PowerManager
import kotlinx.coroutines.delay

/**
 * Switches on the screen of a phone that sleeps. Only a lock that anybody could swipe away goes
 * with it: a code, a pattern or a finger is for the user, and nothing here tries to get past it.
 */
internal class Waking(context: Context) {
    private val keyguard = context.getSystemService(KeyguardManager::class.java)
    private val power = context.getSystemService(PowerManager::class.java)

    private val isAwake get() = power.isInteractive && !keyguard.isKeyguardLocked

    /** Throws when the phone sleeps and has to stay as it is. */
    fun check(mayWake: Boolean) {
        if (!isAwake && (!mayWake || keyguard.isDeviceLocked)) throw locked()
    }

    /** From [service], because only that may open something while the app is in the background. */
    suspend fun wake(service: Context) {
        if (isAwake) return
        service.startActivity(Intent(service, WakeActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        repeat(LOOKS) {
            delay(PAUSE_MILLIS)
            if (isAwake) return
        }
        throw locked()
    }

    private fun locked() = NativeError("locked", "The phone is locked")

    private companion object {
        const val LOOKS = 40
        const val PAUSE_MILLIS = 100L
    }
}
