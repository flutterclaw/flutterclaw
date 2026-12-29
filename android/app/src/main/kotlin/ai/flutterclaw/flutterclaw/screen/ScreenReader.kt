package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenElement
import android.graphics.Rect
import android.text.InputType
import android.view.accessibility.AccessibilityNodeInfo
import kotlin.math.abs

/** Turns what is on the screen into words, and words back into something to touch. */
internal class ScreenReader {
    /** An element as the agent knows it. [row] is what is written in it when it has no words itself. */
    private class Seen(val node: AccessibilityNodeInfo, val app: String?, val element: ScreenElement, val row: Row)

    /** What the ids of the last look mean. */
    @Volatile
    private var seen = emptyList<Seen>()

    fun forget() {
        seen = emptyList()
    }

    /** What is worth telling of [windows], which are in order from the top. */
    fun read(windows: List<AccessibilityNodeInfo>, most: Int): Pair<List<ScreenElement>, Boolean> {
        val found = ArrayList<Triple<AccessibilityNodeInfo, ScreenElement, Set<String>>>()
        var isComplete = true
        for ((window, root) in windows.withIndex()) {
            /** The elements around the current one, with their depth. */
            val around = ArrayDeque<Pair<Int, Long>>()
            isComplete = root.walk { node, depth ->
                while (around.isNotEmpty() && around.last().first >= depth) around.removeLast()
                if (!isWorthwhile(node)) return@walk true
                if (found.size >= most) return@walk false
                val element = describe(node, found.size, around.lastOrNull()?.second, window)
                around.addLast(depth to element.id)
                found += Triple(node, element, wordsIn(node, element))
                true
            } && isComplete
        }
        val rows = Row.allOf(found.map { it.third })
        seen = found.mapIndexed { index, (node, element) ->
            Seen(node, node.packageName?.toString(), element, rows[index])
        }
        return found.map { it.second } to isComplete
    }

    /**
     * What [id] stands for now, and the root of its window. A list takes the row that left it for
     * another one, and a page can have moved, so what the element says decides, and not only that it
     * is there. [windows] are those it may be in: the system still knows what lies behind them.
     */
    fun element(id: Long, windows: List<AccessibilityNodeInfo>): Pair<AccessibilityNodeInfo, AccessibilityNodeInfo> {
        val then = seen.getOrNull(id.toInt()) ?: throw gone()
        if (then.node.refresh() && then.node.isVisibleToUser && isSame(then, then.node)) {
            windows.firstOrNull { it.windowId == then.node.windowId }?.let { return then.node to it }
        }
        var best: Pair<AccessibilityNodeInfo, AccessibilityNodeInfo>? = null
        var most = -1
        var least = Long.MAX_VALUE
        for (root in windows) {
            root.walk { node, _ ->
                if (isSame(then, node)) {
                    val alike = then.row.alike(wordsIn(node, then.element))
                    val bounds = boundsOf(node)
                    val distance = abs(bounds.left - then.element.left) + abs(bounds.top - then.element.top)
                    if (alike > most || alike == most && distance < least) {
                        most = alike
                        least = distance
                        best = node to root
                    }
                }
                true
            }
        }
        return best ?: throw gone()
    }

    private fun gone() = NativeError("notFound", "The element is not on the screen any more")

    private fun isSame(then: Seen, node: AccessibilityNodeInfo): Boolean {
        if (node.packageName?.toString() != then.app) return false
        val was = then.element
        val now = describe(node, 0, null, 0)
        if (now.role != was.role || now.resourceName != was.resourceName || now.hint != was.hint ||
            now.isEditable != was.isEditable || now.isPassword != was.isPassword
        ) {
            return false
        }
        // The user or the agent writes into a field.
        if (!was.isEditable && now.text != was.text) return false
        return then.row.isStill(wordsIn(node, now))
    }

    /** What is written in something that can be touched and has no words of its own, such as a row. */
    private fun wordsIn(node: AccessibilityNodeInfo, element: ScreenElement): Set<String> {
        if (element.text != null || element.isEditable || !element.isClickable) return emptySet()
        var left = MOST_INSIDE
        return buildSet {
            node.walk { inner, _ ->
                if (!isPassword(inner)) (inner.text ?: inner.contentDescription)?.let { add(it.toString().take(MOST_TEXT)) }
                left-- > 0
            }
        }
    }

    /** Where passwords are, and the pictures of the last apps, so that a picture can leave them out. */
    fun hidden(root: AccessibilityNodeInfo): List<Rect> = buildList {
        val isComplete = root.walk { node, _ ->
            if (isPassword(node) || isOtherApp(node)) add(boundsOf(node))
            true
        }
        // Nobody knows what is in the rest.
        if (!isComplete) add(boundsOf(root))
    }

    private fun isWorthwhile(node: AccessibilityNodeInfo) = !node.text.isNullOrBlank() ||
        !node.contentDescription.isNullOrBlank() || node.isClickable || node.isEditable ||
        node.isScrollable || node.isCheckable

    private fun describe(node: AccessibilityNodeInfo, id: Int, parent: Long?, window: Int): ScreenElement {
        val bounds = boundsOf(node)
        val isPassword = isPassword(node)
        val label = node.contentDescription
        val text = when {
            isPassword || node.isShowingHintText -> null
            // What a field is called is not what is in it.
            node.isEditable -> node.text
            else -> node.text ?: label
        }
        return ScreenElement(
            id = id.toLong(),
            role = roleOf(node),
            text = text?.toString()?.take(MOST_TEXT)?.takeIf { it.isNotBlank() },
            hint = (node.hintText ?: label?.takeIf { node.isEditable })?.toString()?.take(MOST_TEXT),
            resourceName = node.viewIdResourceName?.substringAfter(":id/"),
            left = bounds.left.toLong(),
            top = bounds.top.toLong(),
            right = bounds.right.toLong(),
            bottom = bounds.bottom.toLong(),
            parent = parent,
            window = window.toLong(),
            isClickable = node.isClickable,
            isEditable = node.isEditable,
            isScrollable = node.isScrollable,
            isChecked = if (node.isCheckable) isChecked(node) else null,
            isFocused = node.isFocused,
            isEnabled = node.isEnabled,
            isPassword = isPassword,
        )
    }

    // The new form has a third state, half checked, which counts as not checked here.
    @Suppress("DEPRECATION")
    private fun isChecked(node: AccessibilityNodeInfo) = node.isChecked

    /** The last part of the name of the widget, such as `Button`. */
    private fun roleOf(node: AccessibilityNodeInfo) =
        node.className?.toString()?.substringAfterLast('.')?.ifEmpty { null } ?: "View"

    companion object {
        private const val MOST_TEXT = 2_000
        private const val MOST_INSIDE = 40

        /** What the launchers of Android and of phone makers call the list of the last apps. */
        private val LAST_APPS = setOf("overview_panel", "recents_view", "recents_container")

        /** The list of the last apps shows what is in each, also in those the user has not allowed. */
        private fun isOtherApp(node: AccessibilityNodeInfo) =
            node.isVisibleToUser && node.viewIdResourceName?.substringAfter(":id/") in LAST_APPS

        fun boundsOf(node: AccessibilityNodeInfo) = Rect().also(node::getBoundsInScreen)

        /** Also when the user made the password visible, which only changes how it is drawn. */
        fun isPassword(node: AccessibilityNodeInfo): Boolean {
            if (node.isPassword) return true
            val variation = node.inputType and InputType.TYPE_MASK_VARIATION
            return when (node.inputType and InputType.TYPE_MASK_CLASS) {
                InputType.TYPE_CLASS_TEXT -> variation == InputType.TYPE_TEXT_VARIATION_PASSWORD ||
                    variation == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD ||
                    variation == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD
                InputType.TYPE_CLASS_NUMBER -> variation == InputType.TYPE_NUMBER_VARIATION_PASSWORD
                else -> false
            }
        }
    }
}
