package ai.flutterclaw.fc_native.background

import ai.flutterclaw.fc_native.FcNative
import ai.flutterclaw.fc_native.core.Settings
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import androidx.core.content.edit

/**
 * Wakes the phone from time to time while the agents are to be reachable. In between it sleeps,
 * and nothing in Dart advances: a connection can be dead for hours before anybody notices. The
 * pulse is also what finds a service that is gone.
 *
 * It is an alarm of the kind that is not exact and allowed in Doze, where Android lets about one
 * through every nine minutes. While the service is gone it is an exact one: only for that kind Android
 * lets an app start its service from the background without an exception from the battery
 * optimization. Main thread only.
 */
internal class Pulse(
    private val context: Context,
    private val settings: Settings,
    private val isWanted: () -> Boolean,
    private val isServiceRunning: () -> Boolean,
) {
    private val alarms = context.getSystemService(AlarmManager::class.java)

    /** 0 for never. Kept, because the system forgets alarms when the phone restarts. */
    var minutes: Long
        get() = settings.preferences.getLong(MINUTES, 0)
        set(value) {
            settings.preferences.edit { putLong(MINUTES, value) }
            arm()
        }

    /**
     * Android did not let the last one start the service. Then there is little to do, and the next
     * one comes later.
     */
    var wasRefused: Boolean
        get() = settings.preferences.getBoolean(REFUSED, false)
        set(value) {
            if (value != wasRefused) settings.preferences.edit { putBoolean(REFUSED, value) }
        }

    val goesOn get() = minutes > 0 && isWanted()

    /** Sets the next one, or none. */
    @SuppressLint("MissingPermission") // Asked right before, on every version that knows it.
    fun arm() {
        if (!goesOn) return alarms.cancel(beating())
        val bringsBack = !isServiceRunning() && alarms.mayBeExact
        val pause = when {
            wasRefused -> maxOf(minutes, REFUSED_MINUTES)
            bringsBack -> GONE_MINUTES
            else -> minutes
        }
        val at = SystemClock.elapsedRealtime() + pause * 60_000
        if (bringsBack) {
            alarms.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, beating())
        } else {
            alarms.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, beating())
        }
    }

    private fun beating() = PendingIntent.getBroadcast(
        context,
        0,
        Intent(context, PulseReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private companion object {
        const val MINUTES = "pulse.minutes"
        const val REFUSED = "pulse.refused"
        const val REFUSED_MINUTES = 60L

        /** Whoever writes to the agents meanwhile waits. */
        const val GONE_MINUTES = 1L
    }
}

internal class PulseReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = FcNative.of(context).pulsed(goAsync())
}
