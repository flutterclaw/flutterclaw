package ai.flutterclaw.fc_native.service

import ai.flutterclaw.fc_native.NativeServiceRun
import ai.flutterclaw.fc_native.NativeServiceStartReason
import ai.flutterclaw.fc_native.NativeServiceStop
import ai.flutterclaw.fc_native.core.Settings
import androidx.core.content.edit

/**
 * Since when the service runs and why, and whether the one before ended as it should. The process
 * can end without a word, so what matters is on disk while the service still runs.
 *
 * [isMeantToStay] says whether the user wants the agents to be reachable all the time. Only then
 * is a service that is gone an outage.
 */
internal class ServiceLog(
    private val settings: Settings,
    private val isMeantToStay: () -> Boolean,
    private val now: () -> Long = System::currentTimeMillis,
) {
    /** Null while no service runs in this process. */
    var run: NativeServiceRun? = null
        private set

    /**
     * They pressed *Stop*. Until they open the app nothing starts the service: no boot, no update,
     * no charger and no pulse.
     */
    val wasStoppedByUser get() = settings.preferences.getBoolean(STOPPED, false)

    fun started(reason: NativeServiceStartReason) {
        val at = now()
        // A clock that was set back would tell of an outage in the future.
        val seen = settings.preferences.getLong(SEEN, 0).takeIf { it in 1..at }
        run = NativeServiceRun(at, reason, goneSinceMillis = seen)
        settings.preferences.edit { remove(STOPPED) }
        seen()
    }

    /** It still runs. [isLast] when there may be no time to write it down later. */
    fun seen(isLast: Boolean = false) {
        if (run == null || !isMeantToStay()) return
        settings.preferences.edit(commit = isLast) { putLong(SEEN, now()) }
    }

    fun ended(by: NativeServiceStop) {
        if (by == NativeServiceStop.SYSTEM) seen() else forget()
        if (by == NativeServiceStop.USER) settings.preferences.edit { putBoolean(STOPPED, true) }
        run = null
    }

    /** They are back in the app, which may start the service again. */
    fun userIsBack() = settings.preferences.edit { remove(STOPPED) }

    /** Nobody expects the service any more, so nobody misses it. */
    fun forget() = settings.preferences.edit { remove(SEEN) }

    private companion object {
        const val SEEN = "service.seen"
        const val STOPPED = "service.stopped"
    }
}
