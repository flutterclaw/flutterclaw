package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.ScreenReply
import ai.flutterclaw.flutterclaw.R
import android.annotation.SuppressLint
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.ViewTreeObserver
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.LinearLayout
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.widget.doAfterTextChanged

/**
 * The field of the bar for an answer in the words of the user. The keyboard comes with a touch on
 * it and not before, because the bar takes the keys away from the app below as long as they write:
 * [onWriting] says when that begins and ends.
 */
internal class BarReply(private val bar: View, private val onWriting: (Boolean) -> Unit) {
    private val block = bar.findViewById<LinearLayout>(R.id.control_reply)
    private val field = bar.findViewById<BarField>(R.id.control_reply_text)
    private val send = bar.findViewById<Button>(R.id.control_reply_send)
    private val keyboard = bar.context.getSystemService(InputMethodManager::class.java)

    private var onSend: ((String) -> Unit)? = null
    private var hadKeyboard = false

    var isWriting = false
        private set

    /** Not before the user can have seen what they are asked. */
    var isReady = false
        set(value) {
            field = value
            refresh()
        }

    init {
        // One line for the keyboard, so that it has a button to send, and several to the eye.
        field.setHorizontallyScrolling(false)
        field.maxLines = MOST_LINES
        field.doAfterTextChanged { refresh() }
        field.setOnEditorActionListener { _, action, _ ->
            (action == EditorInfo.IME_ACTION_SEND).also { if (it) send() }
        }
        listenForTouch()
        send.setOnClickListener { send() }
        bar.viewTreeObserver.addOnWindowFocusChangeListener(
            ViewTreeObserver.OnWindowFocusChangeListener { hasFocus -> if (hasFocus && isWriting) showKeyboard() },
        )
        ViewCompat.setOnApplyWindowInsetsListener(bar) { _, insets ->
            val hasKeyboard = insets.isVisible(WindowInsetsCompat.Type.ime())
            // Before that it is the keyboard of the app, which goes when the bar gets the keys.
            if (isWriting && field.hasWindowFocus()) {
                // Whoever puts the keyboard away wants to go on in the app.
                if (hadKeyboard && !hasKeyboard) bar.post(::stop)
                hadKeyboard = hasKeyboard
            }
            insets
        }
    }

    @SuppressLint("ClickableViewAccessibility") // A screen reader clicks.
    private fun listenForTouch() {
        field.setOnTouchListener { _, event ->
            if (event.actionMasked == MotionEvent.ACTION_UP) start()
            false
        }
        field.setOnClickListener { start() }
    }

    fun show(reply: ScreenReply?, onSend: (button: String, text: String) -> Unit) {
        stop()
        this.onSend = reply?.let { shown -> { text -> onSend(shown.id, text) } }
        isReady = false
        block.visibility = if (reply == null) View.GONE else View.VISIBLE
        field.hint = reply?.hint
        field.setText(reply?.draft)
        send.text = reply?.send
    }

    fun hide() {
        stop()
        onSend = null
        block.visibility = View.GONE
        field.text = null
    }

    /** Beside the field, the button leaves a row for the keyboard. */
    fun lieDown(isLow: Boolean) {
        block.orientation = if (isLow) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
        field.layoutParams = LinearLayout.LayoutParams(if (isLow) 0 else MATCH_PARENT, WRAP_CONTENT, if (isLow) 1f else 0f)
        send.layoutParams = LinearLayout.LayoutParams(if (isLow) WRAP_CONTENT else MATCH_PARENT, WRAP_CONTENT).apply {
            val gap = bar.resources.getDimensionPixelSize(R.dimen.control_bar_margin)
            if (isLow) marginStart = gap else topMargin = gap
        }
    }

    private fun refresh() {
        send.isEnabled = isReady && !field.text.isNullOrBlank()
        send.alpha = if (send.isEnabled) 1f else FAINT
    }

    private fun send() {
        val text = field.text?.trim()?.toString().orEmpty()
        if (send.isEnabled && text.isNotEmpty()) onSend?.invoke(text)
    }

    private fun start() {
        if (isWriting || onSend == null) return
        isWriting = true
        field.onBack = ::stop
        onWriting(true)
        field.requestFocus()
        if (field.hasWindowFocus()) showKeyboard()
    }

    private fun showKeyboard() {
        keyboard.showSoftInput(field, 0)
    }

    private fun stop() {
        if (!isWriting) return
        isWriting = false
        hadKeyboard = false
        field.onBack = null
        keyboard.hideSoftInputFromWindow(field.windowToken, 0)
        field.clearFocus()
        onWriting(false)
    }

    private companion object {
        const val MOST_LINES = 4
        const val FAINT = 0.5f
    }
}
