package ai.flutterclaw.fc_native.service

import ai.flutterclaw.fc_native.NativeHold
import ai.flutterclaw.fc_native.NativeServiceStartReason
import ai.flutterclaw.fc_native.NativeServiceStop
import ai.flutterclaw.fc_native.NativeServiceTriggers
import ai.flutterclaw.fc_native.NativeWakeReason
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.Woken
import ai.flutterclaw.fc_native.background.SystemReceiver
import ai.flutterclaw.fc_native.core.Settings
import android.app.AlarmManager
import android.app.ForegroundServiceStartNotAllowedException
import android.app.Service
import android.content.Intent
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings.Global
import java.time.Duration
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Robolectric.buildService
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowAlarmManager
import org.robolectric.shadows.ShadowPowerManager

/** The service of a phone that lies in a drawer and is to answer for months. */
class UpkeepTest : PhoneTest() {
    private val alarms = application.getSystemService(AlarmManager::class.java)
    private val next get() = shadowOf(alarms).peekNextScheduledAlarm()
    private val always = NativeServiceTriggers(onBoot = true, whileCharging = false)

    /** Android does what the app asked for. */
    private fun startAsked(): FcService? {
        val intent = shadow.nextStartedService ?: return null
        val service = buildService(FcService::class.java, intent).create().startCommand(0, 1).get()
        settle()
        return service
    }

    private fun begin(reason: NativeServiceStartReason = NativeServiceStartReason.APP): FcService {
        assertTrue(native.service.startFromBackground(reason))
        return assertNotNull(startAsked())
    }

    private fun battery(isPlugged: Boolean, tenths: Int = 250) {
        application.sendStickyBroadcast(
            Intent(Intent.ACTION_BATTERY_CHANGED)
                .putExtra(BatteryManager.EXTRA_PLUGGED, if (isPlugged) BatteryManager.BATTERY_PLUGGED_AC else 0)
                .putExtra(BatteryManager.EXTRA_TEMPERATURE, tenths),
        )
    }

    private fun plug(isPlugged: Boolean) {
        battery(isPlugged)
        val action = if (isPlugged) Intent.ACTION_POWER_CONNECTED else Intent.ACTION_POWER_DISCONNECTED
        application.sendBroadcast(Intent(action))
        settle()
    }

    private val isAwake get() = ShadowPowerManager.getLatestWakeLock()?.isHeld ?: false
    private val wifiLocks get() = shadowOf(application.getSystemService(WifiManager::class.java)).activeLockCount

    @Test
    fun `it holds the phone awake while it charges`() {
        native.serviceHold.wanted = NativeHold.WHILE_CHARGING
        battery(isPlugged = false)
        val service = begin()
        assertFalse(isAwake)
        plug(true)
        assertTrue(isAwake)
        assertEquals(1, wifiLocks)
        plug(false)
        assertFalse(isAwake)
        assertEquals(0, wifiLocks)
        plug(true)
        native.service.stop()
        assertFalse(isAwake)
        assertEquals(0, wifiLocks)
        service.onDestroy()
    }

    @Test
    fun `a hot battery gets the chance to cool down`() {
        native.serviceHold.wanted = NativeHold.WHILE_CHARGING
        battery(isPlugged = true)
        begin()
        assertTrue(isAwake)
        battery(isPlugged = true, tenths = 460)
        native.serviceHold.review()
        assertFalse(isAwake)
        battery(isPlugged = true)
        native.serviceHold.review()
        assertTrue(isAwake)
        shadowOf(application.getSystemService(PowerManager::class.java))
            .setCurrentThermalStatus(PowerManager.THERMAL_STATUS_SEVERE)
        settle()
        assertFalse(isAwake)
    }

    @Test
    fun `whoever wants it never holds it, or on battery too`() {
        begin()
        plug(true)
        assertFalse(isAwake)
        plug(false)
        native.serviceHold.wanted = NativeHold.ALWAYS
        assertTrue(isAwake)
        // A service that the system has started knows it without Dart.
        newProcess()
        assertEquals(NativeHold.ALWAYS, native.serviceHold.wanted)
    }

    @Test
    fun `no pulse holds it for ever`() {
        native.serviceHold.wanted = NativeHold.ALWAYS
        begin()
        pass(Duration.ofMinutes(59))
        native.serviceHold.review()
        pass(Duration.ofMinutes(59))
        assertTrue(isAwake)
        assertEquals(1, wifiLocks)
        pass(Duration.ofMinutes(2))
        assertFalse(isAwake)
        assertEquals(0, wifiLocks)
    }

    @Test
    fun `a pulse comes again and again and looks after the connections`() {
        native.triggers.current = always
        native.pulse.minutes = 10
        begin()
        val events = listen(native.events.events)
        repeat(3) {
            val pulse = assertNotNull(next)
            assertTrue(pulse.isAllowWhileIdle)
            assertEquals(AlarmManager.ELAPSED_REALTIME_WAKEUP, pulse.type)
            val pause = pulse.triggerAtMs - SystemClock.elapsedRealtime()
            assertTrue(pause in 9 * 60_000L..10 * 60_000L, "$pause")
            shadowOf(alarms).fireAlarm(pulse)
            settle()
        }
        assertEquals(List(3) { NativeWakeReason.PULSE }, events.heard.filterIsInstance<Woken>().map { it.reason })
    }

    @Test
    fun `without the wish there is none`() {
        native.pulse.minutes = 10
        assertNull(next)
        val service = begin()
        assertNotNull(next, "as long as it runs, for the charger for example")
        service.onStartCommand(Intent(FcService.ACTION_STOP), 0, 2)
        assertNull(next)
        native.triggers.current = always
        assertNull(next, "they said stop")
        begin()
        assertNotNull(next)
        native.triggers.current = NativeServiceTriggers(onBoot = false, whileCharging = false)
        native.service.stop()
        assertNull(next)
    }

    @Test
    fun `it finds a service that is gone`() {
        native.triggers.current = always
        native.pulse.minutes = 10
        begin()
        newProcess()
        shadowOf(alarms).fireAlarm(assertNotNull(next))
        settle()
        assertNotNull(startAsked())
        assertEquals(NativeServiceStartReason.PULSE, native.serviceLog.run?.reason)
    }

    @Test
    fun `a service that Android does not let back in is soon brought back by an exact alarm`() {
        ShadowAlarmManager.setCanScheduleExactAlarms(true)
        native.triggers.current = always
        native.pulse.minutes = 10
        begin()
        // The system starts it again after it had to end the process, and refuses the foreground.
        newProcess()
        val again = buildService(FcService::class.java).create().get()
        shadowOf(again).setThrowInStartForeground(ForegroundServiceStartNotAllowedException("in the background"))
        assertEquals(Service.START_NOT_STICKY, again.onStartCommand(null, 0, 1))
        // Only this kind of alarm lets an app start its service.
        val pulse = assertNotNull(next)
        assertEquals(0, pulse.windowLengthMs)
        assertTrue(pulse.triggerAtMs - SystemClock.elapsedRealtime() <= 60_000)
        shadowOf(alarms).fireAlarm(pulse)
        settle()
        assertNotNull(startAsked())
        assertTrue(assertNotNull(next).triggerAtMs - SystemClock.elapsedRealtime() > 9 * 60_000)
    }

    @Test
    fun `a pulse survives a restart of the phone`() {
        native.triggers.current = always
        native.pulse.minutes = 10
        shadowOf(alarms).scheduledAlarms.clear()
        newProcess()
        SystemReceiver().onReceive(application, Intent(Intent.ACTION_BOOT_COMPLETED))
        assertNotNull(next)
        startAsked()
        assertEquals(NativeServiceStartReason.BOOT, native.serviceLog.run?.reason)
    }

    @Test
    fun `the message of a boot without a boot is not taken for one`() {
        fun boots(count: Int) =
            Global.putInt(application.contentResolver, Global.BOOT_COUNT, count)
        native.triggers.current = always
        boots(7)
        begin()
        newProcess()
        // Android 15 sends it when an app that was stopped in the settings is opened.
        SystemReceiver().onReceive(application, Intent(Intent.ACTION_BOOT_COMPLETED))
        startAsked()
        assertEquals(NativeServiceStartReason.APP, native.serviceLog.run?.reason)
        newProcess()
        boots(8)
        SystemReceiver().onReceive(application, Intent(Intent.ACTION_BOOT_COMPLETED))
        startAsked()
        assertEquals(NativeServiceStartReason.BOOT, native.serviceLog.run?.reason)
    }

    @Test
    fun `it says since when it runs and why`() {
        assertNull(native.serviceLog.run)
        begin()
        val run = assertNotNull(native.serviceLog.run)
        assertEquals(NativeServiceStartReason.APP, run.reason)
        assertNull(run.goneSinceMillis)
        newProcess()
        // The system starts it again without an intent.
        buildService(FcService::class.java).create().get().onStartCommand(null, 0, 1)
        assertEquals(NativeServiceStartReason.SYSTEM, native.serviceLog.run?.reason)
    }

    @Test
    fun `only a service that should have gone on was missing`() {
        var now = 1000L
        var isMeantToStay = true
        val settings = Settings(application)
        fun process() = ServiceLog(settings, { isMeantToStay }) { now }

        val first = process().apply { started(NativeServiceStartReason.APP) }
        assertNull(first.run?.goneSinceMillis)
        now = 5000
        first.seen()
        // The process ends without a word.
        now = 90_000
        val second = process().apply { started(NativeServiceStartReason.BOOT) }
        assertEquals(5000, second.run?.goneSinceMillis)
        assertEquals(90_000, second.run?.startedAtMillis)

        second.ended(NativeServiceStop.USER)
        assertTrue(second.wasStoppedByUser)
        val third = process().apply { started(NativeServiceStartReason.APP) }
        assertFalse(third.wasStoppedByUser)
        assertNull(third.run?.goneSinceMillis)

        third.ended(NativeServiceStop.SYSTEM)
        assertNull(third.run)
        now = 100_000
        // They have chosen something else in the meantime.
        process().forget()
        assertNull(process().apply { started(NativeServiceStartReason.APP) }.run?.goneSinceMillis)

        isMeantToStay = false
        process().forget()
        process().started(NativeServiceStartReason.CHARGER)
        assertNull(process().apply { started(NativeServiceStartReason.CHARGER) }.run?.goneSinceMillis)
    }
}
