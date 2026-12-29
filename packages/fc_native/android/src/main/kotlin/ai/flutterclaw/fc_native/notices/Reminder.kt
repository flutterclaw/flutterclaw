package ai.flutterclaw.fc_native.notices

import ai.flutterclaw.fc_native.KeptReminder
import ai.flutterclaw.fc_native.NoticeSpec
import ai.flutterclaw.fc_native.NoticeTopic
import ai.flutterclaw.fc_native.ReminderSpec
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
import org.json.JSONArray
import org.json.JSONObject

/** A reminder as it waits on disk. */
internal data class Reminder(
    val notice: NoticeSpec,
    /** When it comes the next time. */
    val atMillis: Long,
    /** On the clock of the phone. Null for one that comes once. */
    val time: LocalTime?,
    /** Monday is 1. */
    val weekdays: Set<Int>,
    val details: String,
) {
    val id get() = notice.id
    val isRepeating get() = time != null && weekdays.isNotEmpty()

    /** The first moment after [now] at which one that repeats comes, where the phone is now. */
    fun after(now: Long, zone: ZoneId = ZoneId.systemDefault()): Reminder {
        if (time == null || weekdays.isEmpty()) return this
        val today = Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
        // A week later is the same weekday again, for one whose time today is over.
        val next = (0L..7L).asSequence()
            .map(today::plusDays)
            .filter { it.dayOfWeek.value in weekdays }
            // An hour that a change of the clocks leaves out moves on by itself.
            .map { it.atTime(time).atZone(zone).toInstant().toEpochMilli() }
            .first { it > now }
        return copy(atMillis = next)
    }

    fun kept() = KeptReminder(
        id = id,
        title = notice.title,
        body = notice.body,
        atMillis = atMillis,
        hour = time?.hour?.toLong(),
        minute = time?.minute?.toLong(),
        weekdays = weekdays.sorted().map(Int::toLong),
        details = details,
    )

    fun toJson(): JSONObject = JSONObject()
        .put("id", id)
        .put("title", notice.title)
        .put("body", notice.body)
        .put("hidden", notice.hiddenText)
        .put("payload", notice.payload)
        .put("silent", notice.isSilent)
        .put("at", atMillis)
        .putOpt("time", time?.toString())
        .put("weekdays", JSONArray(weekdays.sorted()))
        .put("details", details)

    companion object {
        fun of(spec: ReminderSpec): Reminder {
            val hour = spec.hour
            val minute = spec.minute
            return Reminder(
                notice = spec.notice.let {
                    notice(it.id, it.title, it.body, it.hiddenText, it.payload, it.isSilent)
                },
                atMillis = spec.atMillis,
                time = if (hour == null || minute == null) null else LocalTime.of(hour.toInt(), minute.toInt()),
                weekdays = spec.weekdays.map(Long::toInt).filter { it in 1..7 }.toSet(),
                details = spec.details,
            )
        }

        fun from(json: JSONObject) = Reminder(
            notice = notice(
                id = json.getString("id"),
                title = json.getString("title"),
                body = json.getString("body"),
                hiddenText = json.getString("hidden"),
                payload = json.getString("payload"),
                isSilent = json.getBoolean("silent"),
            ),
            atMillis = json.getLong("at"),
            time = json.optString("time").ifEmpty { null }?.let(LocalTime::parse),
            weekdays = json.getJSONArray("weekdays").let { days -> (0 until days.length()).map(days::getInt).toSet() },
            details = json.getString("details"),
        )

        fun notice(
            id: String,
            title: String,
            body: String,
            hiddenText: String,
            payload: String = "",
            isSilent: Boolean = false,
        ) = NoticeSpec(
            id = id,
            topic = NoticeTopic.REMINDERS,
            title = title,
            body = body,
            hiddenText = hiddenText,
            buttons = emptyList(),
            payload = payload,
            isSilent = isSilent,
            atMillis = 0,
        )
    }
}
