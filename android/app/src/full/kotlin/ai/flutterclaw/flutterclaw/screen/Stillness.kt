package ai.flutterclaw.flutterclaw.screen

import android.view.accessibility.AccessibilityEvent
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Hears from the system what changes in the apps, so that nobody has to look again and again.
 * Only while an agent operates the phone: every event wakes this process.
 */
internal class Stillness(private val now: () -> Long) {
    private val changes = MutableStateFlow(0L)

    @Volatile
    private var lastChange = 0L

    @Volatile
    private var began = 0L

    @Volatile
    private var ended = 0L

    /** How many changes the last look has seen. */
    @Volatile
    private var known = 0L

    fun hear(event: AccessibilityEvent, ourPackage: String) {
        val app = event.packageName?.toString() ?: return
        // The bar and the clock change without a reason in the app.
        if (app == ourPackage || app == ProtectedApps.SYSTEM_UI) return
        if (event.className?.toString()?.substringAfterLast('.') in ALWAYS_MOVING) return
        lastChange = now()
        changes.value += 1
    }

    /** Remembers when [action] was, because what comes after it belongs to it. */
    suspend fun <T> acting(action: suspend () -> T): T {
        began = now()
        ended = Long.MAX_VALUE
        try {
            return action()
        } finally {
            ended = now()
        }
    }

    @Volatile
    private var looked = 0L

    fun looking() {
        known = changes.value
        looked = now()
    }

    /**
     * Returns when nothing has changed for a moment since the last action. An app that shows no
     * change at all gets a little longer for its first one.
     */
    suspend fun settle() {
        val end = now() + MOST_MILLIS
        while (true) {
            val heard = changes.value
            val due = if (lastChange >= began) maxOf(lastChange, ended) + QUIET_MILLIS else ended + FIRST_MILLIS
            val left = minOf(due, end) - now()
            if (left <= 0) return
            withTimeoutOrNull(left) { changes.first { it != heard } }
        }
    }

    /** Whether something changed since the last look, or does so within [mostMillis]. */
    suspend fun next(mostMillis: Long): Boolean {
        withTimeoutOrNull(mostMillis) { changes.first { it != known } } ?: return false
        // A video changes all the time, and nobody needs to look at each of its pictures.
        delay((looked + LOOKS_APART_MILLIS - now()).coerceIn(0, LOOKS_APART_MILLIS))
        return true
    }

    /** Waits for the next change, for [mostMillis] at most. */
    suspend fun change(mostMillis: Long) {
        val heard = changes.value
        withTimeoutOrNull(mostMillis) { changes.first { it != heard } }
    }

    companion object {
        /** What the service asks the system for. Windows are left out: ours come and go too. */
        const val EVENTS = AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED or
            AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED or
            AccessibilityEvent.TYPE_VIEW_SCROLLED or
            AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED

        const val QUIET_MILLIS = 200L
        const val FIRST_MILLIS = 350L
        const val MOST_MILLIS = 1_500L
        private const val LOOKS_APART_MILLIS = 300L

        private val ALWAYS_MOVING = setOf("ProgressBar", "Chronometer", "TextClock")
    }
}
