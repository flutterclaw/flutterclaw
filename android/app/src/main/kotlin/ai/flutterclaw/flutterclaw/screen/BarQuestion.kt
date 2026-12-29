package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.ScreenQuestion
import ai.flutterclaw.fc_native.ScreenQuestionButton
import ai.flutterclaw.flutterclaw.R
import android.text.method.ScrollingMovementMethod
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.TextView

/** What the user pressed, and [text] when they wrote something. */
internal class BarAnswer(val question: String, val button: String, val opensApp: Boolean, val text: String? = null)

/**
 * The part of the bar that asks the user something. It lies in a window of the service, which no
 * agent reads or touches.
 */
internal class BarQuestion(
    private val bar: View,
    private val reply: BarReply,
    private val onAnswer: (BarAnswer) -> Unit,
) {
    private val block = bar.findViewById<View>(R.id.control_question)
    private val buttons = bar.findViewById<ViewGroup>(R.id.control_answers)

    private var shown: String? = null

    val isShown get() = shown != null

    fun show(question: ScreenQuestion) {
        shown = question.id
        bar.findViewById<TextView>(R.id.control_question_title).text = question.title
        bar.findViewById<TextView>(R.id.control_question_text).apply {
            text = question.text
            visibility = if (question.text.isBlank()) View.GONE else View.VISIBLE
            movementMethod = ScrollingMovementMethod()
            scrollTo(0, 0)
        }
        buttons.removeAllViews()
        reply.show(question.reply) { button, text -> answer(BarAnswer(question.id, button, opensApp = false, text)) }
        question.buttons.forEach { add(question.id, it) }
        fit()
        block.visibility = View.VISIBLE
        // A finger that was on its way to something else is no answer.
        bar.postDelayed({ if (shown == question.id) setEnabled(true) }, PAUSE_MILLIS)
    }

    /**
     * Makes room for everything that is needed now, on the screen as it is held. All of the
     * question has to be readable, and the buttons have to stay on the screen, above a keyboard
     * while the user writes.
     */
    fun fit() {
        if (shown == null) return
        val screen = bar.resources.displayMetrics
        val margin = bar.resources.getDimensionPixelSize(R.dimen.control_bar_margin)
        val most = bar.resources.getDimensionPixelSize(R.dimen.control_question_width)
        block.layoutParams = block.layoutParams.apply { width = minOf(screen.widthPixels - 2 * margin, most) }
        val isLow = screen.heightPixels < screen.widthPixels
        val percent = when {
            !reply.isWriting -> MOST_PERCENT
            isLow -> LOW_WRITING_PERCENT
            else -> WRITING_PERCENT
        }
        bar.findViewById<TextView>(R.id.control_question_text).maxHeight = screen.heightPixels * percent / 100
        reply.lieDown(isLow)
        // The other answers are there again without the keyboard.
        buttons.visibility = if (reply.isWriting) View.GONE else View.VISIBLE
    }

    private fun add(question: String, button: ScreenQuestionButton) {
        val view = LayoutInflater.from(bar.context).inflate(R.layout.control_answer, buttons, false) as Button
        view.text = button.label
        view.isEnabled = false
        view.filterTouchesWhenObscured = true
        view.setOnClickListener { answer(BarAnswer(question, button.id, button.opensApp)) }
        buttons.addView(view)
    }

    private fun answer(answer: BarAnswer) {
        if (shown != answer.question) return
        hide(answer.question)
        onAnswer(answer)
    }

    private fun setEnabled(isEnabled: Boolean) {
        for (index in 0 until buttons.childCount) buttons.getChildAt(index).isEnabled = isEnabled
        reply.isReady = isEnabled
    }

    fun hide(id: String) {
        if (shown != id) return
        shown = null
        block.visibility = View.GONE
        reply.hide()
        buttons.removeAllViews()
    }

    companion object {
        private const val MOST_PERCENT = 35
        private const val WRITING_PERCENT = 15
        private const val LOW_WRITING_PERCENT = 6
        const val PAUSE_MILLIS = 600L
    }
}
