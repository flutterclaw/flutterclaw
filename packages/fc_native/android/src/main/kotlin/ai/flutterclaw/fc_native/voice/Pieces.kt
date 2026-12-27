package ai.flutterclaw.fc_native.voice

import java.text.BreakIterator

/**
 * Where to cut [text] so that no piece has more than [longest] letters: after a sentence, else after
 * a word, and only else anywhere, but never inside a letter. The answer is where each piece begins.
 */
internal fun beginnings(text: String, longest: Int): List<Int> {
    val starts = mutableListOf(0)
    if (text.length <= longest) return starts
    val breaks = listOf(BreakIterator.getSentenceInstance(), BreakIterator.getWordInstance())
    breaks.forEach { it.setText(text) }
    while (text.length - starts.last() > longest) {
        val start = starts.last()
        val limit = start + longest
        starts += breaks.firstNotNullOfOrNull { found -> found.preceding(limit + 1).takeIf { it > start } }
            ?: if (text[limit].isLowSurrogate() && longest > 1) limit - 1 else limit
    }
    return starts
}
