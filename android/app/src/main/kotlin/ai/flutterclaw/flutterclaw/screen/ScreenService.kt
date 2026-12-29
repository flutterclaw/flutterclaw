package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.flutterclaw.FlutterClawAccessibilityService
import ai.flutterclaw.flutterclaw.FlutterClawApplication
import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.content.Intent
import android.os.Build
import android.view.accessibility.AccessibilityEvent

/**
 * The eyes and hands of [ScreenControl], alive as long as the user has it switched on. The settings
 * of the system know it by this name or by the one of [FlutterClawAccessibilityService].
 */
open class ScreenService : AccessibilityService() {
    private val control get() = (application as FlutterClawApplication).screen

    override fun onServiceConnected() {
        follow(false)
        control.connected(this)
    }

    /** Whether the system sends what happens in the apps. */
    internal var follows = false
        private set

    /**
     * While an agent operates the phone the system sends what changes, so that nobody has to wait
     * longer than needed, and lets this service type where an app takes text only from a keyboard.
     * Each event wakes the app, so there are none at any other time.
     */
    fun follow(isWanted: Boolean) {
        follows = isWanted
        keepsCopies(isWanted)
        val info = serviceInfo ?: return
        info.eventTypes = if (isWanted) Stillness.EVENTS else 0
        info.notificationTimeout = EVENT_PAUSE_MILLIS
        if (Build.VERSION.SDK_INT >= 33) {
            val keyboard = AccessibilityServiceInfo.FLAG_INPUT_METHOD_EDITOR
            info.flags = if (isWanted) info.flags or keyboard else info.flags and keyboard.inv()
        }
        serviceInfo = info
    }

    /**
     * With a copy of the screen in this process it is faster to read, but the system keeps the
     * copy fresh by sending every change of every app. That is only worth it while an agent looks.
     */
    private fun keepsCopies(isWanted: Boolean) {
        if (Build.VERSION.SDK_INT >= 33) setCacheEnabled(isWanted)
    }

    /** The next look asks the apps again. */
    fun refreshCopies() {
        if (Build.VERSION.SDK_INT >= 33) clearCache()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) = control.heard(event)

    override fun onInterrupt() = Unit

    override fun onUnbind(intent: Intent?): Boolean {
        control.disconnected(this)
        return super.onUnbind(intent)
    }

    private companion object {
        /** An app that draws all the time sends one event in this time and not hundreds. */
        const val EVENT_PAUSE_MILLIS = 50L
    }
}
