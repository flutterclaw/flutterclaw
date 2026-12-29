package ai.flutterclaw.flutterclaw.screen

import android.app.Activity
import android.app.KeyguardManager
import android.os.Build
import android.os.Bundle
import android.view.WindowManager

/** Shows nothing. It is what Android wants to see before it switches on the screen. See [Waking]. */
class WakeActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON,
            )
        }
        val keyguard = getSystemService(KeyguardManager::class.java)
        // With a code the system would ask for it here, which nobody has asked for.
        if (keyguard.isDeviceLocked || !keyguard.isKeyguardLocked) return leave()
        keyguard.requestDismissKeyguard(
            this,
            object : KeyguardManager.KeyguardDismissCallback() {
                override fun onDismissError() = finish()

                override fun onDismissSucceeded() = finish()

                override fun onDismissCancelled() = finish()
            },
        )
    }

    /** Not before the window was there, because that is what switches the screen on. */
    private fun leave() {
        window.decorView.postDelayed(::finish, SHOWN_MILLIS)
    }

    private companion object {
        const val SHOWN_MILLIS = 500L
    }
}
