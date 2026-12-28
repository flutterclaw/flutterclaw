package ai.flutterclaw.fc_native.device

import ai.flutterclaw.fc_native.ClockAlarm
import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.core.Settings
import android.provider.AlarmClock
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.Calendar
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import org.junit.Test

class DeviceTest : PhoneTest() {
    private val evening = LocalDateTime.of(2026, 3, 1, 21, 0)
    private val clock = ClockApp(application) { evening }

    private fun alarm(hour: Long, days: List<Long> = emptyList(), date: LocalDateTime? = null) =
        ClockAlarm("", "Up", hour, 30, days, date?.atZone(ZoneId.systemDefault())?.toInstant()?.toEpochMilli(), isOn = true)

    @Test
    fun `days of the week are those of Android`() {
        val days = clock.alarm(alarm(7, listOf(1, 7))).getIntegerArrayListExtra(AlarmClock.EXTRA_DAYS)
        assertEquals<List<Int>?>(listOf(Calendar.MONDAY, Calendar.SUNDAY), days)
    }

    @Test
    fun `an alarm for another day than the next is refused, not set for the wrong one`() {
        clock.alarm(alarm(7, date = evening.plusDays(1)))
        clock.alarm(alarm(22, date = evening))
        for (date in listOf(evening, evening.plusDays(2))) {
            assertEquals("unsupported", assertFailsWith<NativeError> { clock.alarm(alarm(7, date = date)) }.code)
        }
    }

    @Test
    fun `an hour that does not exist is an error and not a crash`() {
        for (hour in listOf(-1L, 24L)) {
            assertEquals("failed", assertFailsWith<NativeError> { clock.alarm(alarm(hour)) }.code)
        }
    }

    private val minute = 60_000L
    private val log get() = StepLog(Settings(application))

    @Test
    fun `steps between two looks`() {
        log.add(StepLog.Sample(100 * minute, 0, 1_000))
        log.add(StepLog.Sample(200 * minute, 0, 3_500))
        assertEquals(2_500, log.count(100 * minute, 200 * minute))
        assertEquals(2_500, log.count(95 * minute, 210 * minute))
        // Nobody looked in the middle.
        assertNull(log.count(150 * minute, 200 * minute))
    }

    @Test
    fun `a restart begins to count at zero`() {
        log.add(StepLog.Sample(100 * minute, 0, 1_000))
        log.add(StepLog.Sample(200 * minute, 150 * minute, 40))
        assertNull(log.count(100 * minute, 200 * minute))
        assertEquals(40, log.count(150 * minute, 200 * minute))
    }

    @Test
    fun `hours without a step are known`() {
        for (at in listOf(100L, 160L, 220L, 280L)) log.add(StepLog.Sample(at * minute, 0, 500))
        assertEquals(0, log.count(130 * minute, 250 * minute))
    }
}
