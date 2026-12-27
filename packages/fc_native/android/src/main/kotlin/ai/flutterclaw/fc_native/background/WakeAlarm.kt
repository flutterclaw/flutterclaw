package ai.flutterclaw.fc_native.background

import ai.flutterclaw.fc_native.FcNative
import ai.flutterclaw.fc_native.NativeWakeReason
import ai.flutterclaw.fc_native.core.Settings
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
 * It rings a few minutes late at most, and up to an hour while the phone lies still and sleeps
 * deeply. The exact kind needs a permission that is meant for alarm clocks and calendars.
 */
internal class WakeAlarm(
    private val context: Context,
    private val settings: Settings,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val alarms = context.getSystemService(AlarmManager::class.java)

    val isPending get() = settings.preferences.contains(AT)

    fun schedule(atMillis: Long?) {
        settings.preferences.edit { if (atMillis == null) remove(AT) else putLong(AT, atMillis) }
        arm()
    }

    /** After a restart or an update. */
    fun arm() {
        if (!isPending) {
            alarms.cancel(ringing(AWAKE))
            alarms.cancel(ringing(ASLEEP))
            return
        }
        // One that is overdue comes soon, but not in the middle of a restart.
        val at = maxOf(settings.preferences.getLong(AT, 0), now() + SOON_MILLIS)
        // Android joins alarms with those of other apps, within bounds that are its own: an hour,
        // and before Android 12 much more. This one names them, but waits for a phone that sleeps.
        alarms.setWindow(AlarmManager.RTC_WAKEUP, at, WINDOW_MILLIS, ringing(AWAKE))
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, ringing(ASLEEP))
    }

    /** Whichever of the two came first. */
    fun rang() = schedule(null)

    private fun ringing(way: Int) = PendingIntent.getBroadcast(
        context,
        way,
        Intent(context, WakeReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private companion object {
        const val AT = "wake.at"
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
        native.alarm.rang()
        native.wake(NativeWakeReason.ALARM, goAsync())
    }
}
