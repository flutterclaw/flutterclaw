package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.InputMethod
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.view.KeyEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT
import android.view.accessibility.AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT
import android.view.accessibility.AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE
import androidx.annotation.RequiresApi
import kotlinx.coroutines.delay

/**
 * Writes into a field. Not every app understands the same way, so it looks at the field after each
 * one, and takes the next only when nothing has changed: text must not be there twice. That takes a
 * while, so [checkTurn] throws before each of them when the user has the phone.
 */
internal class Typist(private val service: AccessibilityService, private val checkTurn: () -> Unit) {
    /** Returns whether the field shows what was written. */
    suspend fun write(field: AccessibilityNodeInfo, text: String, isAdded: Boolean): Boolean {
        if (!field.isEditable) throw NativeError("failed", "The element does not take text")
        val before = textOf(field)
        val wanted = if (isAdded) before + text else text
        val ways = listOf<suspend () -> Boolean>(
            { field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, setting(wanted)) },
            { selected(field, before, isAdded) && Build.VERSION.SDK_INT >= 33 && commit(text) },
            { selected(field, before, isAdded) && paste(field, text) },
        )
        for (way in ways) {
            checkTurn()
            if (!way()) continue
            repeat(CHECKS) {
                field.refresh()
                if (isAlike(textOf(field), wanted)) return true
                delay(CHECK_MILLIS)
            }
            // An app may write a number or a date in its own way.
            if (textOf(field) != before) return false
        }
        throw NativeError("failed", "The app did not take the text")
    }

    /**
     * Writes into a field that hides its text, so that nobody can see whether it is right. Only the
     * way that says itself whether it worked is taken: the clipboard is for no password.
     */
    fun writeHidden(field: AccessibilityNodeInfo, text: String) {
        if (!field.isEditable) throw NativeError("failed", "The element does not take text")
        checkTurn()
        if (!field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, setting(text))) {
            throw NativeError("failed", "The app did not take the text")
        }
    }

    private fun textOf(field: AccessibilityNodeInfo) =
        if (field.isShowingHintText) "" else field.text?.toString().orEmpty()

    private fun setting(text: String) =
        Bundle().apply { putCharSequence(ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }

    /** Puts the cursor where the text belongs. */
    private suspend fun selected(field: AccessibilityNodeInfo, before: String, isAdded: Boolean): Boolean {
        if (!field.isFocused) {
            field.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
            field.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            // The system tells the keyboard about the field a moment later.
            repeat(CHECKS) {
                if (!field.refresh() || !field.isFocused) delay(CHECK_MILLIS)
            }
        }
        if (!field.isFocused) return false
        val range = Bundle().apply {
            putInt(ACTION_ARGUMENT_SELECTION_START_INT, if (isAdded) before.length else 0)
            putInt(ACTION_ARGUMENT_SELECTION_END_INT, before.length)
        }
        // What an app does not select would stay beside the new text.
        checkTurn()
        return field.performAction(AccessibilityNodeInfo.ACTION_SET_SELECTION, range) || before.isEmpty()
    }

    /** As a keyboard does. */
    @RequiresApi(33)
    private fun commit(text: String): Boolean {
        val connection = connection() ?: return false
        checkTurn()
        connection.commitText(text, 1, null)
        return true
    }

    /**
     * The last way. An app without the keyboard may not read what the user has copied, so it cannot
     * be put back in most cases, and the text of the agent must not stay there either.
     */
    private suspend fun paste(field: AccessibilityNodeInfo, text: String): Boolean {
        val clipboard = service.getSystemService(ClipboardManager::class.java)
        val copied = clipboard.primaryClip
        val clip = ClipData.newPlainText("", text)
        if (Build.VERSION.SDK_INT >= 33) {
            clip.description.extras =
                PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
        }
        clipboard.setPrimaryClip(clip)
        try {
            checkTurn()
            if (!field.performAction(AccessibilityNodeInfo.ACTION_PASTE)) return false
            delay(CHECK_MILLIS)
            return true
        } finally {
            when {
                copied != null -> clipboard.setPrimaryClip(copied)
                Build.VERSION.SDK_INT >= 28 -> clipboard.clearPrimaryClip()
            }
        }
    }

    /** Presses a key of a keyboard, in the field that is selected. */
    fun press(code: Int) {
        val connection = if (Build.VERSION.SDK_INT >= 33) connection() else null
        connection ?: throw NativeError("failed", "No field takes this key now")
        checkTurn()
        if (Build.VERSION.SDK_INT >= 33) {
            connection.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
            connection.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
        }
    }

    @RequiresApi(33)
    private fun connection(): InputMethod.AccessibilityInputConnection? =
        service.inputMethod?.takeIf { it.currentInputStarted }?.currentInputConnection

    private companion object {
        const val CHECKS = 5
        const val CHECK_MILLIS = 60L

        /** Apps put spaces and signs into numbers. */
        fun isAlike(shown: String, wanted: String) = shown == wanted ||
            wanted.any(Char::isLetterOrDigit) &&
            shown.filter(Char::isLetterOrDigit) == wanted.filter(Char::isLetterOrDigit)
    }
}
