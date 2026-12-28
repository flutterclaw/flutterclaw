package ai.flutterclaw.fc_native.lock

import ai.flutterclaw.fc_native.NativeAbsence
import ai.flutterclaw.fc_native.engine.UiState
import android.os.SystemClock

/**
 * Remembers when the app left the screen, and whether a window that brings something back to
 * it was the reason. The clock runs from the start of the phone, also while it sleeps, and nobody can set it.
 */
internal class Absences(private val now: () -> Long = SystemClock::elapsedRealtime) : UiState.Listener {
    private var leftAt: Long? = null
    private var isErrand = false
    private var openedAt: Long? = null

    val last: NativeAbsence?
        get() = leftAt?.let { NativeAbsence(now() - it, isErrand) }

    /** Our window opens another one. It covers ours a moment later, or not at all. */
    fun openedWindow() {
        openedAt = now()
    }

    override fun onForeground(isForeground: Boolean) {
        if (isForeground) return
        val left = now()
        leftAt = left
        isErrand = openedAt?.let { left - it <= OPENING_MILLIS } ?: false
        openedAt = null
    }

    private companion object {
        /** The most that an app needs to appear. */
        const val OPENING_MILLIS = 3_000L
    }
}
