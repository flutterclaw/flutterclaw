package ai.flutterclaw.flutterclaw.screen

/**
 * What is written in something that can be touched and has no words of its own, in the order of
 * reading. [name] is the first of it that no other row beside it says, so that Ana is not taken for
 * Bob because both have "mobile", "Call" and "Message".
 */
internal class Row private constructor(private val words: Set<String>, private val name: String?) {
    fun alike(now: Set<String>) = words.count { it in now }

    /**
     * Whether [now] is written in the same row. It can count its messages and show the last one, but
     * its name and most of it stay. A short row says nothing else, so only its numbers may change.
     */
    fun isStill(now: Set<String>): Boolean {
        if (words.none { tells(it) && it !in now }) return true
        return words.count(::tells) > 2 && name != null && name in now && alike(now) * 2 >= words.size
    }

    companion object {
        /** The rows with these [words], which are on the screen together. */
        fun allOf(words: List<Set<String>>): List<Row> {
            val often = words.flatten().groupingBy { it }.eachCount()
            return words.map { row -> Row(row, row.firstOrNull { tells(it) && often[it] == 1 }) }
        }

        /** Whether [words] are more than a count or a time. */
        private fun tells(words: String) = words.any(Char::isLetter) || words.count(Char::isDigit) > 4
    }
}
