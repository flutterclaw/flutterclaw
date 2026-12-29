package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import android.accessibilityservice.AccessibilityService
import android.graphics.Point
import android.graphics.Rect
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo

// What is on the screen. Each of these asks another app, and the system waits up to five seconds
// for one that hangs, so none of them belongs on the main thread.

/** From top to bottom, without the bar and the marks of this service. */
internal fun AccessibilityService.otherWindows(): List<AccessibilityWindowInfo> =
    windows.filter { it.type != AccessibilityWindowInfo.TYPE_ACCESSIBILITY_OVERLAY }

/** The window that the user would type into. */
internal fun AccessibilityService.activeWindow(): AccessibilityWindowInfo =
    otherWindows().firstOrNull { it.isActive } ?: throw NativeError("failed", "The app shows nothing that can be read")

internal fun AccessibilityWindowInfo.content(): AccessibilityNodeInfo =
    root ?: throw NativeError("failed", "The app shows nothing that can be read")

internal fun AccessibilityService.appInFront(): String? =
    otherWindows().firstOrNull { it.isActive }?.root?.packageName?.toString()

internal fun AccessibilityService.isKeyboardOpen() =
    windows.any { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }

/**
 * The windows of apps that the user can reach, from top to bottom: the one in front, menus and
 * lists that lie on it, and what stands beside it on a divided screen. A page behind a dialog is
 * none of them, although the system still names it.
 */
internal fun AccessibilityService.reachableWindows(): List<AccessibilityWindowInfo> {
    val all = otherWindows()
    val front = all.indexOfFirst { it.isActive }
    return all.filterIndexed { index, window ->
        when {
            index == front -> true
            window.type != AccessibilityWindowInfo.TYPE_APPLICATION -> false
            index < front -> true
            else -> all.take(index).none {
                it.type == AccessibilityWindowInfo.TYPE_APPLICATION && Rect.intersects(it.bounds(), window.bounds())
            }
        }
    }
}

/**
 * Whether this is only the clock or the buttons of the system. A message that comes in lies in the
 * same window as the clock, which is higher then.
 */
internal fun isSystemBar(root: AccessibilityNodeInfo, bounds: Rect, screen: Point) =
    root.packageName?.toString() == ProtectedApps.SYSTEM_UI &&
        minOf(bounds.width(), bounds.height()) * BAR_PART <= maxOf(screen.x, screen.y)

/** The bars of the system are thinner than this part of the longer side of the screen. */
private const val BAR_PART = 12

internal fun AccessibilityWindowInfo.bounds() = Rect().also(::getBoundsInScreen)

/** What is left of this without [other]. */
internal fun Rect.without(other: Rect): List<Rect> {
    if (!Rect.intersects(this, other)) return listOf(this)
    val upper = maxOf(top, other.top)
    val lower = minOf(bottom, other.bottom)
    return listOf(
        Rect(left, top, right, upper),
        Rect(left, lower, right, bottom),
        Rect(left, upper, maxOf(left, other.left), lower),
        Rect(minOf(right, other.right), upper, right, lower),
    ).filter { it.width() > 0 && it.height() > 0 }
}
