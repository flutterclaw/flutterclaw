package ai.flutterclaw.fc_native.device

import ai.flutterclaw.fc_native.ClockAlarm
import ai.flutterclaw.fc_native.core.Failures
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.AlarmClock
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import java.util.Calendar

/** Alarms and timers belong to the clock app of the phone, which takes orders and tells nothing. */
internal class ClockApp(
    private val context: Context,
    private val now: () -> LocalDateTime = LocalDateTime::now,
) {
    val hasAlarms get() = isThere(Intent(AlarmClock.ACTION_SET_ALARM))

    val hasTimers get() = isThere(Intent(AlarmClock.ACTION_SET_TIMER))

    private fun isThere(intent: Intent) =
        context.packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY) != null

    fun alarm(alarm: ClockAlarm): Intent {
        if (alarm.hour !in 0..23 || alarm.minute !in 0..59) {
            throw Failures.failed("${alarm.hour}:${alarm.minute} is not a time")
        }
        val time = LocalTime.of(alarm.hour.toInt(), alarm.minute.toInt())
        val date = alarm.dateMillis
        if (date != null && alarm.weekdays.isEmpty()) checkDate(time, date)
        val intent = Intent(AlarmClock.ACTION_SET_ALARM)
            .putExtra(AlarmClock.EXTRA_HOUR, time.hour)
            .putExtra(AlarmClock.EXTRA_MINUTES, time.minute)
            .putExtra(AlarmClock.EXTRA_MESSAGE, alarm.label)
            .putExtra(AlarmClock.EXTRA_SKIP_UI, true)
        if (alarm.weekdays.isNotEmpty()) {
            intent.putIntegerArrayListExtra(AlarmClock.EXTRA_DAYS, ArrayList(alarm.weekdays.map(::calendarDay)))
        }
        return intent
    }

    /** The clock app rings at the next time the hour comes. It cannot be told a date. */
    private fun checkDate(time: LocalTime, dateMillis: Long) {
        val wanted: LocalDate = Instant.ofEpochMilli(dateMillis).atZone(ZoneId.systemDefault()).toLocalDate()
        val now = now()
        val next = if (time > now.toLocalTime()) now.toLocalDate() else now.toLocalDate().plusDays(1)
        if (wanted != next) throw Failures.unsupported("Android can only set an alarm within the next 24 hours")
    }

    fun timer(seconds: Long, label: String): Intent {
        if (seconds !in 1..MOST_SECONDS) throw Failures.unsupported("A timer can have 1 second to 24 hours")
        return Intent(AlarmClock.ACTION_SET_TIMER)
            .putExtra(AlarmClock.EXTRA_LENGTH, seconds.toInt())
            .putExtra(AlarmClock.EXTRA_MESSAGE, label)
            .putExtra(AlarmClock.EXTRA_SKIP_UI, true)
    }

    /** Ours starts with Monday as 1, the one of Android with Sunday. */
    private fun calendarDay(weekday: Long): Int {
        if (weekday !in 1..7) throw Failures.failed("$weekday is not a day of the week")
        return if (weekday == 7L) Calendar.SUNDAY else weekday.toInt() + 1
    }

    private companion object {
        const val MOST_SECONDS = 86_400L
    }
}
