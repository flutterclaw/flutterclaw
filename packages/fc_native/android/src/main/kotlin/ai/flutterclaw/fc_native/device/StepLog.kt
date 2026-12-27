package ai.flutterclaw.fc_native.device

import ai.flutterclaw.fc_native.core.Settings
import androidx.core.content.edit
import kotlin.math.abs

/**
 * Remembers what the step counter said and when.
 *
 * The counter of the phone only knows the steps since the last restart. To say how many there
 * were in a period, we need its value at the beginning of the period, and only have it for the
 * moments at which the app looked.
 */
internal class StepLog(private val settings: Settings) {
    /** [boot] is when the phone started, which tells one count from the next. */
    data class Sample(val at: Long, val boot: Long, val steps: Long)

    private var samples = settings.preferences.getString(KEY, null).orEmpty().split(';')
        .mapNotNull(::parse)

    fun add(sample: Sample) {
        val last = samples.lastOrNull()
        // Between two samples with the same count nothing happened, so the ones between them add
        // nothing.
        val isStill = samples.size >= 2 && last!!.isSameCountAs(sample) && last.steps == sample.steps &&
            samples[samples.size - 2].let { it.isSameCountAs(last) && it.steps == last.steps }
        samples = ((if (isStill) samples.dropLast(1) else samples) + sample)
            .filter { it.at > sample.at - KEPT_MILLIS }
            .takeLast(MOST)
        settings.preferences.edit { putString(KEY, samples.joinToString(";") { "${it.at},${it.boot},${it.steps}" }) }
    }

    /** The steps between two moments, or null when that is not known well enough. */
    fun count(from: Long, to: Long): Long? {
        val start = valueAt(from) ?: startOfCount(from) ?: return null
        val end = valueAt(to) ?: return null
        // Steps before a restart are lost if nobody looked in between.
        if (!start.isSameCountAs(end)) return null
        return (end.steps - start.steps).takeIf { it >= 0 }
    }

    private fun valueAt(moment: Long): Sample? {
        val before = samples.lastOrNull { it.at <= moment }
        val after = samples.firstOrNull { it.at >= moment }
        if (before != null && after != null && before.isSameCountAs(after) && before.steps == after.steps) {
            return before
        }
        return listOfNotNull(before, after)
            .filter { abs(it.at - moment) <= TOLERANCE_MILLIS }
            .minByOrNull { abs(it.at - moment) }
    }

    /** The phone started close to [moment], and then the count was zero. */
    private fun startOfCount(moment: Long): Sample? = samples
        .firstOrNull { abs(it.boot - moment) <= TOLERANCE_MILLIS }
        ?.let { Sample(it.boot, it.boot, 0) }

    /** The clock of the phone is corrected now and then, so the start is not always the same. */
    private fun Sample.isSameCountAs(other: Sample) = abs(boot - other.boot) < SAME_BOOT_MILLIS

    private fun parse(text: String): Sample? {
        val parts = text.split(',').mapNotNull { it.toLongOrNull() }
        return if (parts.size == 3) Sample(parts[0], parts[1], parts[2]) else null
    }

    private companion object {
        const val KEY = "steps"
        const val MOST = 500
        const val KEPT_MILLIS = 8L * 24 * 60 * 60 * 1000
        const val TOLERANCE_MILLIS = 15L * 60 * 1000
        const val SAME_BOOT_MILLIS = 60_000L
    }
}
