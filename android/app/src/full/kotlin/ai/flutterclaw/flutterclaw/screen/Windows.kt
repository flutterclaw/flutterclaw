package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import android.accessibilityservice.AccessibilityService
import android.graphics.Rect
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo

// What is on the screen. Each of these asks another app, and the system waits up to five seconds
// for one that hangs, so none of them belongs on the main thread.

/** From top to bottom, without the bar and the marks of this service. */
internal fun AccessibilityService.otherWindows(): List<AccessibilityWindowInfo> =
    windows.filter { it.type != AccessibilityWindowInfo.TYPE_ACCESSIBILITY_OVERLAY }

/** The content of the window that the user would type into. */
internal fun AccessibilityService.activeRoot(): AccessibilityNodeInfo =
    activeRootOrNull() ?: throw NativeError("failed", "The app shows nothing that can be read")

internal fun AccessibilityService.appInFront(): String? = activeRootOrNull()?.packageName?.toString()

private fun AccessibilityService.activeRootOrNull() = otherWindows().firstOrNull { it.isActive }?.root

internal fun AccessibilityWindowInfo.bounds() = Rect().also(::getBoundsInScreen)
