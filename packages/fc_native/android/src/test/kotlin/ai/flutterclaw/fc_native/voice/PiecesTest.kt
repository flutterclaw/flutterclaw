package ai.flutterclaw.fc_native.voice

import kotlin.test.assertEquals
import org.junit.Test

class PiecesTest {
    private fun pieces(text: String, longest: Int): List<String> {
        val starts = beginnings(text, longest)
        return starts.mapIndexed { index, start -> text.substring(start, starts.getOrElse(index + 1) { text.length }) }
    }

    @Test
    fun `cuts after sentences, else after words`() {
        assertEquals(listOf("One two."), pieces("One two.", 8))
        assertEquals(listOf("One two. ", "Three four. ", "Five"), pieces("One two. Three four. Five", 14))
        assertEquals(listOf("aaaa ", "bbbb ", "cccc"), pieces("aaaa bbbb cccc", 7))
    }

    @Test
    fun `cuts a word without an end, but never a letter`() {
        assertEquals(listOf("aaa", "aaa", "a"), pieces("aaaaaaa", 3))
        val letter = "\uD835\uDCB3"
        assertEquals(listOf(letter, letter, letter), pieces(letter.repeat(3), 3))
        assertEquals(12, pieces("字".repeat(12), 1).size)
    }

    @Test
    fun `loses nothing`() {
        val text = "Hello there. ".repeat(700) + "x".repeat(9000)
        val pieces = pieces(text, 4000)
        assertEquals(text, pieces.joinToString(""))
        assertEquals(emptyList(), pieces.filter { it.length > 4000 || it.isEmpty() })
    }
}
