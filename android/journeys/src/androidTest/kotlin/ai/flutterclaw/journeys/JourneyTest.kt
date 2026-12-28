package ai.flutterclaw.journeys

import androidx.test.platform.app.InstrumentationRegistry
import java.time.LocalTime
import org.junit.Assert.assertTrue
import org.junit.Test

/** Walks through a journey of test/devices. scripts/ci/android-devices.sh says which one. */
class JourneyTest {
    @Test
    fun journey() {
        val arguments = InstrumentationRegistry.getArguments()
        val walker = Walker(arguments.getString("companion"))
        val text = walker.shell("cat ${arguments.getString("journey")}")
        val traits = arguments.getString("traits", "android,phone").split(",").toSet()
        // Underscores, because `am` splits its arguments at spaces.
        val chapters = arguments.getString("chapters")?.replace('_', ' ')?.split(",")
        val log = walker.output.resolve("journey.log")
        val failures = mutableListOf<String>()
        // One chapter does not need what another one has done, so that one push tells everything.
        for (chapter in readJourney(text, traits)) {
            if (chapters != null && chapter.name !in chapters) continue
            log.appendText("${chapter.name}\n")
            for (step in chapter.steps) {
                try {
                    walker.take(step)
                    val remark = walker.remark?.let { " ($it)" }.orEmpty()
                    log.appendText("  ${LocalTime.now()} $step$remark\n")
                } catch (problem: Exception) {
                    log.appendText("  ${LocalTime.now()} $step FAILED: $problem\n")
                    failures += "${chapter.name}, $step: $problem"
                    walker.shoot("failed-${chapter.name.replace(' ', '-')}")
                    break
                }
            }
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }
}
