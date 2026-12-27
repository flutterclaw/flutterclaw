package ai.flutterclaw.flutterclaw.screen

import android.view.accessibility.AccessibilityNodeInfo

private const val MOST_VISITED = 5_000
private const val MOST_DEPTH = 200

private class Budget(var left: Int)

/**
 * Calls [take] with every element the user sees and its depth, in the order of reading. False
 * when [take] returned false or when there was too much, so that not everything was seen.
 */
internal fun AccessibilityNodeInfo.walk(take: (AccessibilityNodeInfo, Int) -> Boolean): Boolean =
    walk(0, Budget(MOST_VISITED), take)

private fun AccessibilityNodeInfo.walk(
    depth: Int,
    budget: Budget,
    take: (AccessibilityNodeInfo, Int) -> Boolean,
): Boolean {
    // Hidden from the user means hidden from the agent.
    if (!isVisibleToUser) return true
    if (depth > MOST_DEPTH || budget.left-- <= 0 || !take(this, depth)) return false
    for (index in 0 until childCount) {
        // An app can take a view away while we look.
        val child = getChild(index) ?: continue
        if (!child.walk(depth + 1, budget, take)) return false
    }
    return true
}
