package ai.flutterclaw.fc_native.notices

import ai.flutterclaw.fc_native.FcNative
import ai.flutterclaw.fc_native.KeptReminder
import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ReminderSpec
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.Settings
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import androidx.core.content.edit
import org.json.JSONArray
import org.json.JSONException

/**
 * Notices for later. They are on disk, and one alarm of the system rings for the next one, so they
 * come while the app is closed, without Dart, a model or a network.
 *
 * Somebody who wants to be reminded at nine means nine, so this alarm is an exact one, unlike that
 * for routines. Where the user has taken that away, it comes as early as Android lets it.
 */
internal class Reminders(
    private val context: Context,
    private val settings: Settings,
    private val notices: Notices,
    private val old: OldReminders,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val alarms = context.getSystemService(AlarmManager::class.java)

    val areExact get() = Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()

    val all: List<KeptReminder> get() = read().map(Reminder::kept)

    fun remind(spec: ReminderSpec) {
        if (!notices.areOn) throw Failures.permission("Notifications are off")
        val reminder = Reminder.of(spec).after(now())
        write(read().filter { it.id != reminder.id } + reminder)
        arm()
    }

    fun forget(id: String) {
        write(read().filter { it.id != id })
        arm()
    }

    /** Takes over what version 1 had planned, and sets the alarm. For every start of the process. */
    fun start() {
        old.read()?.let { left ->
            val ids = left.map(Reminder::id)
            write(read().filter { it.id !in ids } + left.filter { it.atMillis > now() })
            old.forget()
        }
        arm()
    }

    /**
     * The clock or the time zone changed. "Every day at nine" is at another moment now, and one that
     * is due stays due.
     */
    fun clockChanged() {
        val current = now()
        write(read().map { if (it.atMillis > current) it.after(current) else it })
        arm()
    }

    /** The system forgets its alarms when the phone restarts or the app is updated. */
    @SuppressLint("MissingPermission") // Asked right before, on every version that knows it.
    fun arm() {
        val next = read().minOfOrNull(Reminder::atMillis)
        if (next == null) {
            alarms.cancel(ringing(AWAKE))
            alarms.cancel(ringing(ASLEEP))
            return
        }
        // One that the phone was off for comes now, and not in the middle of its restart.
        val at = maxOf(next, now() + SOON_MILLIS)
        if (areExact) {
            alarms.cancel(ringing(AWAKE))
            alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, ringing(ASLEEP))
        } else {
            // The first is soon enough for a phone that is awake, the second reaches one that sleeps.
            alarms.setWindow(AlarmManager.RTC_WAKEUP, at, WINDOW_MILLIS, ringing(AWAKE))
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, ringing(ASLEEP))
        }
    }

    /**
     * Shows what is due. It is shown before it is crossed off: if the process ends in between, the
     * same notice takes its own place, and none is lost.
     */
    fun rang() {
        val current = now()
        val (due, later) = read().partition { it.atMillis <= current }
        for (reminder in due.sortedBy(Reminder::atMillis)) {
            try {
                notices.show(reminder.notice.copy(atMillis = reminder.atMillis))
            } catch (error: NativeError) {
                // The user has turned all notifications off since then.
                Log.w(TAG, "A reminder is not shown: ${error.code}")
            }
        }
        if (due.isNotEmpty()) write(later + due.filter(Reminder::isRepeating).map { it.after(current) })
        arm()
    }

    private fun read(): List<Reminder> {
        val text = settings.preferences.getString(KEPT, null) ?: return emptyList()
        return try {
            val list = JSONArray(text)
            (0 until list.length()).map { Reminder.from(list.getJSONObject(it)) }
        } catch (error: JSONException) {
            Log.e(TAG, "The reminders cannot be read", error)
            emptyList()
        }
    }

    /** On disk before anybody hears that it worked. */
    private fun write(reminders: List<Reminder>) = settings.preferences.edit(commit = true) {
        if (reminders.isEmpty()) {
            remove(KEPT)
        } else {
            putString(KEPT, JSONArray(reminders.map(Reminder::toJson)).toString())
        }
    }

    private fun ringing(way: Int) = PendingIntent.getBroadcast(
        context,
        way,
        Intent(context, ReminderReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private companion object {
        const val TAG = "FcReminders"
        const val KEPT = "reminders"
        const val SOON_MILLIS = 1_000L

        /** The shortest that Android allows without a permission. */
        const val WINDOW_MILLIS = 10 * 60_000L
        const val AWAKE = 0
        const val ASLEEP = 1
    }
}

internal class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = FcNative.of(context).reminders.rang()
}
