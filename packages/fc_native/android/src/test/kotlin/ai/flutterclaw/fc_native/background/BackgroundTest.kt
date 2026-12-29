package ai.flutterclaw.fc_native.background

import ai.flutterclaw.fc_native.LeaseExpired
import ai.flutterclaw.fc_native.NativeExit
import ai.flutterclaw.fc_native.NativeLease
import ai.flutterclaw.fc_native.NativeLeaseKind
import ai.flutterclaw.fc_native.NativeWakeReason
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.Woken
import ai.flutterclaw.fc_native.core.Settings
import android.app.ActivityManager
import android.app.ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
import android.app.ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE
import android.app.AlarmManager
import android.app.ApplicationExitInfo
import android.app.job.JobScheduler
import android.content.Intent
import java.time.Duration
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowActivityManager
import org.robolectric.shadows.ShadowAlarmManager
import org.robolectric.shadows.ShadowPowerManager

class BackgroundTest : PhoneTest() {
    private val alarms = application.getSystemService(AlarmManager::class.java)
    private val next get() = shadowOf(alarms).peekNextScheduledAlarm()

    /** The broadcast arrives on the main thread, after the code that runs now. */
    private fun ring() {
        shadowOf(alarms).fireAlarm(assertNotNull(next))
        settle()
    }

    private fun lease(id: String, seconds: Long) = NativeLease(id, NativeLeaseKind.TURN, seconds, "Lola", "Works", false)

    @Test
    fun `a lease keeps the processor awake until it is given back`() {
        native.leases.acquire(lease("a", 60))
        val lock = ShadowPowerManager.getLatestWakeLock()
        assertTrue(lock.isHeld)
        native.leases.release("a")
        assertFalse(lock.isHeld)
        assertTrue(native.leases.isIdle)
        // Twice does no harm.
        native.leases.release("a")
    }

    @Test
    fun `a forgotten lease ends by itself and Dart hears of it`() {
        val events = listen(native.events.events)
        native.leases.acquire(lease("a", 60))
        native.leases.acquire(lease("b", 200))
        pass(Duration.ofSeconds(59))
        native.leases.acquire(lease("a", 60))
        pass(Duration.ofSeconds(59))
        assertEquals(emptyList(), events.heard.filterIsInstance<LeaseExpired>())
        pass(Duration.ofSeconds(2))
        assertEquals(listOf("a"), events.heard.filterIsInstance<LeaseExpired>().map { it.leaseId })
        assertFalse(native.leases.isIdle)
    }

    @Test
    fun `nobody can keep the phone awake for more than an hour`() {
        native.leases.acquire(lease("a", Long.MAX_VALUE / 1000))
        pass(Duration.ofMinutes(61))
        assertTrue(native.leases.isIdle)
        assertFalse(ShadowPowerManager.getLatestWakeLock().isHeld)
    }

    @Test
    fun `there is one alarm, and it survives a restart`() {
        val at = System.currentTimeMillis() + 3_600_000
        native.alarm.schedule(at + 5)
        native.alarm.schedule(at)
        // One for a phone that is awake, and one for a phone that sleeps deeply.
        val both = shadowOf(alarms).scheduledAlarms
        assertEquals(listOf(at, at), both.map { it.triggerAtMs })
        assertEquals(listOf(false, true), both.map { it.isAllowWhileIdle })

        shadowOf(alarms).scheduledAlarms.clear()
        newProcess()
        SystemReceiver().onReceive(application, Intent(Intent.ACTION_BOOT_COMPLETED))
        assertEquals(at, next?.triggerAtMs)

        native.alarm.schedule(null)
        assertNull(next)
    }

    @Test
    fun `a routine comes to the minute, also on a phone that sleeps`() {
        ShadowAlarmManager.setCanScheduleExactAlarms(true)
        val at = System.currentTimeMillis() + 3_600_000
        native.alarm.schedule(at)
        val alarm = shadowOf(alarms).scheduledAlarms.single()
        assertEquals(at, alarm.triggerAtMs)
        assertTrue(alarm.isAllowWhileIdle)
        assertEquals(0, alarm.windowLengthMs)
        ring()
        assertEquals(1, startedEngines)
    }

    @Test
    fun `the permission for exact alarms comes and goes`() {
        native.alarm.schedule(System.currentTimeMillis() + 3_600_000)
        assertEquals(2, shadowOf(alarms).scheduledAlarms.size)
        ShadowAlarmManager.setCanScheduleExactAlarms(true)
        SystemReceiver().onReceive(
            application,
            Intent(AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED),
        )
        assertEquals(1, shadowOf(alarms).scheduledAlarms.size)
        native.alarm.schedule(null)
        assertNull(next)
    }

    @Test
    fun `why the service ended the last time`() {
        assertNull(BackgroundReport(application).lastExit())
        val activities = shadowOf(application.getSystemService(ActivityManager::class.java))
        fun end(process: String, at: Long, reason: Int, importance: Int) = activities.addApplicationExitInfo(
            ShadowActivityManager.ApplicationExitInfoBuilder.newBuilder()
                .setProcessName(process).setTimestamp(at).setReason(reason).setImportance(importance).build(),
        )
        end(application.packageName, 1, ApplicationExitInfo.REASON_CRASH, IMPORTANCE_FOREGROUND)
        end(application.packageName, 2, ApplicationExitInfo.REASON_LOW_MEMORY, IMPORTANCE_FOREGROUND_SERVICE)
        end("${application.packageName}:page", 3, ApplicationExitInfo.REASON_CRASH, IMPORTANCE_FOREGROUND)
        assertEquals(NativeExit(2, "memory", wasInService = true), BackgroundReport(application).lastExit())
    }

    @Test
    @Config(sdk = [26, 31, 36])
    fun `the alarm starts Dart and gives it time`() {
        native.alarm.schedule(System.currentTimeMillis() + 1000)
        newProcess()
        shadow.clearStartedServices()
        shadowOf(alarms).fireAlarm(assertNotNull(next))
        settle()
        assertEquals(1, startedEngines)
        val job = application.getSystemService(JobScheduler::class.java).allPendingJobs.single()
        assertEquals(WakeJob::class.java.name, job.service.className)
        // Dart comes later than the event.
        val events = listen(native.events.events)
        assertEquals(listOf(NativeWakeReason.ALARM), events.heard.filterIsInstance<Woken>().map { it.reason })
    }

    @Test
    fun `routines are set again when the clock changes, but only if there are any`() {
        SystemReceiver().onReceive(application, Intent(Intent.ACTION_TIMEZONE_CHANGED))
        assertEquals(0, startedEngines)
    }

    @Test
    fun `an alarm that Dart did not answer rings again, but not for ever`() {
        native.alarm.schedule(System.currentTimeMillis() + 1000)
        repeat(3) {
            // The process ends each time before Dart has looked at its routines.
            newProcess()
            ring()
            val pause = Duration.ofMillis(assertNotNull(next).triggerAtMs - System.currentTimeMillis())
            assertTrue(pause > Duration.ofMinutes(14) && pause <= Duration.ofMinutes(15), "$pause")
        }
        ring()
        assertNull(next)
        assertFalse(native.alarm.isPending)
    }

    @Test
    fun `both alarms of one moment are one ring`() {
        var time = System.currentTimeMillis()
        val alarm = WakeAlarm(application, Settings(application)) { time }
        alarm.schedule(time)
        // The system sends both in one go, before the app has seen the first. What arrives is
        // a copy of what each alarm was set with, which the shadow does not make by itself.
        fun sent() = shadowOf(alarms).scheduledAlarms.map { Intent(shadowOf(it.operation).savedIntent) }
        repeat(3) {
            val both = sent()
            assertEquals(2, both.size)
            time += 900_000
            both.forEach(alarm::rang)
            assertEquals(listOf(time + 900_000, time + 900_000), shadowOf(alarms).scheduledAlarms.map { it.triggerAtMs })
        }
        sent().forEach(alarm::rang)
        assertNull(next)

        // The second one arrives after the answer of Dart to the first.
        alarm.schedule(time)
        val (first, second) = sent()
        alarm.rang(first)
        alarm.schedule(time + 86_400_000)
        alarm.rang(second)
        assertEquals(time + 86_400_000, next?.triggerAtMs)
    }

    @Test
    fun `an answer of Dart takes the place of the repetition`() {
        native.alarm.schedule(System.currentTimeMillis() + 1000)
        ring()
        val tomorrow = System.currentTimeMillis() + 86_400_000
        native.alarm.schedule(tomorrow)
        assertEquals(listOf(tomorrow, tomorrow), shadowOf(alarms).scheduledAlarms.map { it.triggerAtMs })
        ring()
        native.alarm.schedule(null)
        assertNull(next)
    }
}
