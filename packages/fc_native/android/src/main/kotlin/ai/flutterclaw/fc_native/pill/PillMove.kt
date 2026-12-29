package ai.flutterclaw.fc_native.pill

import android.content.SharedPreferences
import androidx.core.content.edit
import kotlin.math.abs

/** The side of the screen the pill is at, and its height as a part of the way down. */
internal data class PillPlace(val isRight: Boolean, val height: Float) {
    fun save(preferences: SharedPreferences) = preferences.edit {
        putBoolean(RIGHT, isRight)
        putFloat(HEIGHT, height)
    }

    companion object {
        private const val RIGHT = "pill.right"
        private const val HEIGHT = "pill.height"

        /** Below the bars and titles of most apps, and above where thumbs are busy. */
        private const val FIRST_HEIGHT = 0.22f

        /** At first where a line of text ends. */
        fun load(preferences: SharedPreferences, isRightToLeft: Boolean) = PillPlace(
            preferences.getBoolean(RIGHT, !isRightToLeft),
            preferences.getFloat(HEIGHT, FIRST_HEIGHT),
        )
    }
}

/** Where a finger leaves the pill. */
internal enum class PillEnd { STAYS, CHANGES_SIDE, GOES }

/**
 * What the user wants when they let go. [outward] is how far the finger went towards the edge that
 * the pill is at, and [speed] how fast it goes there, both negative on the way to the other side.
 */
internal fun endOfMove(outward: Float, vertical: Float, speed: Float, fast: Float, pill: Int, screen: Int): PillEnd {
    val isSwipe = abs(speed) >= fast && abs(outward) > abs(vertical)
    return when {
        outward > 0 && (isSwipe && speed > 0 || outward > pill * GONE_PART) -> PillEnd.GOES
        outward < 0 && (isSwipe && speed < 0 || -outward > (screen - pill) / 2f) -> PillEnd.CHANGES_SIDE
        else -> PillEnd.STAYS
    }
}

/** Pushed so much of its width over the edge, it is meant to go. */
private const val GONE_PART = 0.4f
