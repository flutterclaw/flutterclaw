package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.flutterclaw.FullApplication
import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.os.Build
import android.view.accessibility.AccessibilityEvent

/** The eyes and hands of [ScreenControl], alive as long as the user has it switched on. */
class ScreenService : AccessibilityService() {
    private val control get() = (application as FullApplication).screen

    override fun onServiceConnected() {
        keepsCopies(false)
        control.connected(this)
    }

    /**
     * With a copy of the screen in this process it is faster to read, but the system keeps the
     * copy fresh by sending every change of every app. That is only worth it while an agent looks.
     */
    fun keepsCopies(isWanted: Boolean) {
        if (Build.VERSION.SDK_INT >= 33) setCacheEnabled(isWanted)
    }

    /** The next look asks the apps again. */
    fun refreshCopies() {
        if (Build.VERSION.SDK_INT >= 33) clearCache()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) = Unit

    override fun onInterrupt() = Unit

    override fun onUnbind(intent: Intent?): Boolean {
        control.disconnected(this)
        return super.onUnbind(intent)
    }
}
