package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenElement
import ai.flutterclaw.fc_native.ScreenSnapshot
import android.content.pm.PackageManager
import android.graphics.Point
import android.graphics.Rect
import android.text.InputType
import android.view.accessibility.AccessibilityNodeInfo

/** Turns what is on the screen into words, and words back into something to touch. */
internal class ScreenReader(private val packages: PackageManager, private val apps: ProtectedApps) {
    /** What the ids of the last snapshot mean. */
    @Volatile
    private var found = emptyList<AccessibilityNodeInfo>()

    fun forget() {
        found = emptyList()
    }

    fun read(root: AccessibilityNodeInfo, size: Point, most: Int): ScreenSnapshot {
        apps.check(root)
        val nodes = ArrayList<AccessibilityNodeInfo>()
        val elements = ArrayList<ScreenElement>()
        val isComplete = root.walk { node, depth ->
            if (!isWorthwhile(node)) return@walk true
            if (elements.size >= most) return@walk false
            elements += describe(node, elements.size, depth)
            nodes += node
            true
        }
        found = nodes
        val packageName = root.packageName.toString()
        return ScreenSnapshot(
            packageName = packageName,
            appName = nameOf(packageName),
            width = size.x.toLong(),
            height = size.y.toLong(),
            elements = elements,
            wasTruncated = !isComplete,
        )
    }

    /** Fails when the screen changed so much that the element is gone. */
    fun element(id: Long): AccessibilityNodeInfo {
        val node = found.getOrNull(id.toInt())
        if (node == null || !node.refresh() || !node.isVisibleToUser) {
            throw NativeError("notFound", "The element is not on the screen any more")
        }
        return node
    }

    /** Where passwords are, so that a picture can leave them out. */
    fun passwords(root: AccessibilityNodeInfo): List<Rect> = buildList {
        val isComplete = root.walk { node, _ ->
            if (isPassword(node)) add(boundsOf(node))
            true
        }
        // Nobody knows what is in the rest.
        if (!isComplete) add(boundsOf(root))
    }

    private fun isWorthwhile(node: AccessibilityNodeInfo) = !node.text.isNullOrBlank() ||
        !node.contentDescription.isNullOrBlank() || node.isClickable || node.isEditable ||
        node.isScrollable || node.isCheckable

    private fun describe(node: AccessibilityNodeInfo, id: Int, depth: Int): ScreenElement {
        val bounds = boundsOf(node)
        val isPassword = isPassword(node)
        val text = if (isPassword) null else node.text ?: node.contentDescription
        return ScreenElement(
            id = id.toLong(),
            role = roleOf(node),
            text = text?.toString()?.take(MOST_TEXT)?.takeIf { it.isNotBlank() },
            hint = node.hintText?.toString()?.take(MOST_TEXT),
            resourceName = node.viewIdResourceName?.substringAfter(":id/"),
            left = bounds.left.toLong(),
            top = bounds.top.toLong(),
            right = bounds.right.toLong(),
            bottom = bounds.bottom.toLong(),
            depth = depth.toLong(),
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

    private fun nameOf(packageName: String) = try {
        packages.getApplicationLabel(packages.getApplicationInfo(packageName, 0)).toString()
    } catch (_: PackageManager.NameNotFoundException) {
        packageName
    }

    companion object {
        private const val MOST_TEXT = 2_000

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
