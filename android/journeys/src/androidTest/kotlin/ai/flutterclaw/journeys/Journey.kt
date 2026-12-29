package ai.flutterclaw.journeys

/** One line of a journey, see docs/device-tests.md. */
data class Step(val line: Int, val verb: String, val argument: String) {
    override fun toString() = "line $line: $verb $argument"
}

class Chapter(val name: String) {
    val steps = mutableListOf<Step>()
}

private val only = Regex("^(ios|android|phone|tablet|full|play):\\s*")

/** The chapters of [text] for a device with these [traits], such as `android` and `phone`. */
fun readJourney(text: String, traits: Set<String>): List<Chapter> {
    val chapters = mutableListOf<Chapter>()
    text.lines().forEachIndexed { index, line ->
        var step = line.trim()
        if (step.isEmpty() || step.startsWith("#")) return@forEachIndexed
        var fits = true
        while (true) {
            val match = only.find(step) ?: break
            fits = fits && match.groupValues[1] in traits
            step = step.substring(match.range.last + 1)
        }
        if (!fits) return@forEachIndexed
        val verb = step.substringBefore(' ')
        val argument = step.substringAfter(' ', "").trim()
        if (verb == "chapter") {
            chapters += Chapter(argument)
        } else {
            chapters.last().steps += Step(index + 1, verb, argument)
        }
    }
    return chapters
}
