package ai.flutterclaw.fc_native.notices

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.ReminderSpec
import ai.flutterclaw.fc_native.background.SystemReceiver
import ai.flutterclaw.fc_native.core.Settings
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.TimeZone
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import org.junit.After
import org.junit.Before
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowAlarmManager

class RemindersTest : PhoneTest() {
    private val alarms = application.getSystemService(AlarmManager::class.java)
    private val manager = application.getSystemService(NotificationManager::class.java)
    private val zone = TimeZone.getDefault()
    private var clock = 0L
    private val planned get() = shadowOf(alarms).scheduledAlarms

    @Before
    fun setClock() {
        ShadowAlarmManager.setCanScheduleExactAlarms(true)
        move("Europe/Madrid")
        // A Friday.
        clock = at("2027-03-05T08:00")
    }

    @After
    fun resetClock() = TimeZone.setDefault(zone)

    private fun move(name: String) = TimeZone.setDefault(TimeZone.getTimeZone(name))

    private fun at(text: String) =
        ZonedDateTime.of(java.time.LocalDateTime.parse(text), ZoneId.systemDefault()).toInstant().toEpochMilli()

    /** A new process each time: whatever is not on disk is gone. */
    private fun reminders() =
        Reminders(application, Settings(application), native.notices, OldReminders(application)) { clock }

    private fun once(id: String, at: Long, details: String = "") =
        ReminderSpec(notice(id), at, weekdays = emptyList(), details = details)

    private fun every(id: String, hour: Long, vararg days: Long) =
        ReminderSpec(notice(id), 0, hour, 0, days.toList(), "")

    private fun notice(id: String) = Reminder.notice(
        id = id,
        title = "Call Ana",
        body = "About the keys",
        hiddenText = "A reminder",
        payload = "chat",
    )

    private fun shown(id: String) = manager.activeNotifications.find { it.tag == "notice:$id" }?.notification

    private fun nextOf(id: String) = reminders().all.single { it.id == id }.atMillis

    @Test
    fun `one that is due is shown to the minute, by a process without Dart`() {
        val nine = at("2027-03-05T09:00")
        reminders().remind(once("a", nine, details = "{}"))
        val alarm = planned.single()
        assertEquals(nine, alarm.triggerAtMs)
        assertTrue(alarm.isAllowWhileIdle)
        assertEquals(ReminderReceiver::class.java.name, shadowOf(alarm.operation).savedIntent.component?.className)

        clock = nine - 1
        reminders().rang()
        assertNull(shown("a"))
        clock = nine
        reminders().rang()
        val notice = assertNotNull(shown("a"))
        assertEquals("fc.reminders", notice.channelId)
        assertEquals(Notification.CATEGORY_REMINDER, notice.category)
        assertEquals(nine, notice.`when`)
        assertEquals(
            NotificationManager.IMPORTANCE_HIGH,
            manager.getNotificationChannel("fc.reminders").importance,
        )
        assertEquals(0, startedEngines)
        assertEquals(emptyList(), reminders().all)
        assertEquals(emptyList(), planned)
    }

    @Test
    fun `everything about it survives the disk`() {
        val spec = every("a", 9, 1, 5).copy(details = "{\"chat\":\"7\"}")
        reminders().remind(spec)
        val kept = Settings(application).preferences.getString("reminders", null)
        val read = Reminder.from(org.json.JSONArray(assertNotNull(kept)).getJSONObject(0))
        assertEquals(Reminder.of(spec).after(clock), read)
        val seen = reminders().all.single()
        assertEquals(listOf(9L, 0L), listOf(seen.hour, seen.minute))
        assertEquals(listOf(1L, 5L), seen.weekdays)
        assertEquals("{\"chat\":\"7\"}", seen.details)
    }

    @Test
    fun `one that repeats comes again, at the time on the wall`() {
        reminders().remind(every("work", 9, 1, 2, 3, 4, 5))
        assertEquals(at("2027-03-05T09:00"), nextOf("work"))
        clock = at("2027-03-05T09:00")
        reminders().rang()
        assertNotNull(shown("work"))
        assertEquals(at("2027-03-08T09:00"), nextOf("work"))
        // The clocks change on Sunday the 28th.
        clock = at("2027-03-26T09:00")
        reminders().rang()
        assertEquals(at("2027-03-29T09:00"), nextOf("work"))
        assertEquals(nextOf("work"), planned.single().triggerAtMs)
    }

    @Test
    fun `once a week is the same day of the next week`() {
        val weekly = Reminder(notice("a"), 0, LocalTime.of(8, 0), setOf(5), "")
        assertEquals(at("2027-03-12T08:00"), weekly.after(clock).atMillis)
    }

    @Test
    fun `another time zone moves what repeats and nothing else`() {
        val nine = at("2027-03-05T09:00")
        reminders().remind(once("once", nine))
        reminders().remind(every("daily", 9, 1, 2, 3, 4, 5, 6, 7))
        move("America/New_York")
        reminders().clockChanged()
        assertEquals(nine, nextOf("once"))
        assertEquals(at("2027-03-05T09:00"), nextOf("daily"))
        assertEquals(nine, planned.single().triggerAtMs)
    }

    @Test
    fun `a restart of the phone sets the alarm again and shows what it missed`() {
        val soon = System.currentTimeMillis() + 60_000
        native.reminders.remind(once("a", soon))
        planned.clear()
        newProcess()
        SystemReceiver().onReceive(application, Intent(Intent.ACTION_BOOT_COMPLETED))
        assertEquals(soon, planned.first { it.triggerAtMs == soon }.triggerAtMs)

        // It was off when it was time.
        clock = soon + 3_600_000
        reminders().start()
        assertEquals(clock + 1_000, planned.last().triggerAtMs)
        reminders().rang()
        assertEquals(soon, assertNotNull(shown("a")).`when`)
    }

    @Test
    @Config(sdk = [31])
    fun `without the permission it comes as early as Android lets it`() {
        ShadowAlarmManager.setCanScheduleExactAlarms(false)
        assertFalse(reminders().areExact)
        reminders().remind(once("a", at("2027-03-05T09:00")))
        assertEquals(listOf(false, true), planned.map { it.isAllowWhileIdle })
        ShadowAlarmManager.setCanScheduleExactAlarms(true)
        reminders().arm()
        assertEquals(listOf(true), planned.map { it.isAllowWhileIdle })
    }

    @Test
    fun `a new one with the same id takes its place, and one can be forgotten`() {
        reminders().remind(once("a", clock + 1_000))
        reminders().remind(once("a", clock + 9_000))
        reminders().remind(once("b", clock + 5_000))
        assertEquals(clock + 9_000, nextOf("a"))
        reminders().forget("b")
        assertEquals(clock + 9_000, planned.single().triggerAtMs)
        reminders().forget("a")
        assertEquals(emptyList(), planned)
    }

    @Test
    fun `nothing is promised while notifications are off`() {
        shadowOf(manager).setNotificationsEnabled(false)
        val error = assertFailsWith<NativeError> { reminders().remind(once("a", clock + 1_000)) }
        assertEquals("permission", error.code)
        assertEquals(emptyList(), reminders().all)
    }

    @Test
    fun `what version 1 had planned goes on`() {
        val old = application.getSharedPreferences("scheduled_notifications", Context.MODE_PRIVATE)
        fun entry(id: Int, at: String) =
            """{"id":$id,"title":"Call","body":"Ana","scheduledDateTime":"$at","timeZoneName":"UTC","icon":null}"""
        old.edit().putString(
            "scheduled_notifications",
            "[${entry(1001, "2027-03-05T20:00:00")},${entry(1002, "2020-01-01T00:00:00")},{\"id\":3}]",
        ).commit()
        reminders().start()
        val kept = reminders().all.single()
        assertEquals("reminder:v1-1001", kept.id)
        assertEquals(listOf("Call", "Ana", ""), listOf(kept.title, kept.body, kept.details))
        assertEquals(at("2027-03-05T21:00"), kept.atMillis)
        assertEquals(kept.atMillis, planned.single().triggerAtMs)
        reminders().forget(kept.id)
        reminders().start()
        assertEquals(emptyList(), reminders().all)
    }
}
