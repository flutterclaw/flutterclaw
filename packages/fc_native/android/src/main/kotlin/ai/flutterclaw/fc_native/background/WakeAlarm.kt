package ai.flutterclaw.fc_native.background

import ai.flutterclaw.fc_native.FcNative
import ai.flutterclaw.fc_native.NativeWakeReason
import ai.flutterclaw.fc_native.core.Settings
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.content.edit

/**
 * The one moment the app wants to be woken at, for the next routine. It is stored, because the
 * system forgets alarms when the phone restarts.
 *
 * It rings to the minute, also while the phone lies still and sleeps deeply. Where the user has taken
 * the permission for that away it is a few minutes late, and up to an hour in deep sleep.
 */
internal class WakeAlarm(
    private val context: Context,
    private val settings: Settings,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val alarms = context.getSystemService(AlarmManager::class.java)

    val isPending get() = settings.preferences.contains(AT)

    fun schedule(atMillis: Long?) = remember(atMillis, rings = 0)

    private fun remember(atMillis: Long?, rings: Int) {
        settings.preferences.edit {
            if (atMillis == null) remove(AT) else putLong(AT, atMillis)
            putInt(RINGS, rings)
        }
        arm()
    }

    /** After a restart or an update, or when the permission has changed. */
    @SuppressLint("MissingPermission") // Asked right before, on every version that knows it.
    fun arm() {
        if (!isPending) {
            alarms.cancel(ringing(AWAKE))
            alarms.cancel(ringing(ASLEEP))
            return
        }
        // One that is overdue comes soon, but not in the middle of a restart.
        val at = maxOf(settings.preferences.getLong(AT, 0), now() + SOON_MILLIS)
        if (alarms.mayBeExact) {
            alarms.cancel(ringing(AWAKE))
            alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, ringing(ASLEEP))
            return
        }
        // Android joins alarms with those of other apps, within bounds that are its own: an hour,
        // and before Android 12 much more. This one names them, but waits for a phone that sleeps.
        alarms.setWindow(AlarmManager.RTC_WAKEUP, at, WINDOW_MILLIS, ringing(AWAKE))
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, ringing(ASLEEP))
    }

    /**
     * Whichever of the two came first. Dart sets the next one when it has looked at its routines.
     * If the process ends before that, nobody else would ever wake it, so it rings again.
     */
    fun rang(intent: Intent) {
        // The system often sends both together. The first has moved the moment on by then, and
        // the second must not count as one more ring. Arming again keeps what is due.
        val at = settings.preferences.getLong(AT, 0)
        if (intent.getLongExtra(AT, at) != at) return arm()
        val rings = settings.preferences.getInt(RINGS, 0) + 1
        remember(if (rings > MOST_REPEATS) null else now() + REPEAT_MILLIS, rings)
    }

    private fun ringing(way: Int) = PendingIntent.getBroadcast(
        context,
        way,
        Intent(context, WakeReceiver::class.java).putExtra(AT, settings.preferences.getLong(AT, 0)),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private companion object {
        const val AT = "wake.at"

        /** How often it rang since Dart has set it. */
        const val RINGS = "wake.rings"
        const val REPEAT_MILLIS = 15 * 60_000L

        /** A process that cannot start does not cost energy for ever. */
        const val MOST_REPEATS = 3
        const val SOON_MILLIS = 1_000L

        /** The shortest that Android allows without a permission. */
        const val WINDOW_MILLIS = 10 * 60_000L
        const val AWAKE = 0
        const val ASLEEP = 1
    }
}

internal class WakeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val native = FcNative.of(context)
        native.alarm.rang(intent)
        native.wake(NativeWakeReason.ALARM, goAsync())
    }
}
