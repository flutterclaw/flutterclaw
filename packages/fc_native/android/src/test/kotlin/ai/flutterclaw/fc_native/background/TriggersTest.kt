package ai.flutterclaw.fc_native.background

import ai.flutterclaw.fc_native.NativeServiceStartReason
import ai.flutterclaw.fc_native.NativeServiceTriggers
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.service.FcService
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.content.Context
import android.content.Intent
import androidx.core.content.edit
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Robolectric.buildService
import org.robolectric.shadow.api.Shadow

/** The service of a user who wants to be reachable while the phone charges. */
class TriggersTest : PhoneTest() {
    private val jobs = application.getSystemService(JobScheduler::class.java)
    private val waiting get() = jobs.allPendingJobs.count { it.service.className == ChargingJob::class.java.name }
    private val whileCharging = NativeServiceTriggers(onBoot = false, whileCharging = true)

    /** The phone is plugged in, and the system runs the job, which is used up then. */
    private fun plugIn() {
        val pending = jobs.allPendingJobs.single { it.service.className == ChargingJob::class.java.name }
        jobs.cancel(pending.id)
        val job = buildService(ChargingJob::class.java).create().get()
        job.onStartJob(Shadow.newInstanceOf(JobParameters::class.java))
        shadow.nextStartedService?.let { buildService(FcService::class.java, it).create().startCommand(0, 1) }
        settle()
    }

    private fun unplug() {
        application.sendBroadcast(Intent(Intent.ACTION_POWER_DISCONNECTED))
        settle()
    }

    @Test
    fun `it runs from one charger to the next`() {
        native.triggers.current = whileCharging
        repeat(2) {
            assertEquals(1, waiting)
            plugIn()
            assertTrue(native.service.isRunning)
            unplug()
            assertFalse(native.service.isRunning)
        }
    }

    @Test
    fun `whoever hears of the charger decides about the service`() {
        listen(native.events.events)
        native.triggers.current = whileCharging
        plugIn()
        unplug()
        assertTrue(native.service.isRunning, "a call may still need it")
        assertEquals(1, waiting)
    }

    @Test
    fun `a service that ran before goes on, and the next charger is noticed too`() {
        native.triggers.current = whileCharging
        assertTrue(native.service.startFromBackground(NativeServiceStartReason.BOOT))
        buildService(FcService::class.java, shadow.nextStartedService).create().startCommand(0, 1)
        plugIn()
        unplug()
        assertTrue(native.service.isRunning)
        assertEquals(1, waiting)
    }

    @Test
    fun `a stop lasts until the app is opened, and not until the next charger`() {
        native.triggers.current = whileCharging
        plugIn()
        buildService(FcService::class.java).create().get().onStartCommand(Intent(FcService.ACTION_STOP), 0, 2)
        // A routine wakes the app while the phone still charges, and later the charger comes again.
        newProcess()
        native.triggers.current = whileCharging
        plugIn()
        assertFalse(native.service.isRunning)
        assertEquals(0, waiting, "it would come again at once")
        unplug()
        plugIn()
        assertFalse(native.service.isRunning)
        unplug()
        open().pause().stop()
        plugIn()
        assertTrue(native.service.isRunning)
    }

    @Test
    fun `a process that ended while the phone charged does not end the wish`() {
        native.triggers.current = whileCharging
        plugIn()
        newProcess()
        assertEquals(0, waiting)
        // At each start Dart says again what the user wants.
        native.triggers.current = whileCharging
        assertEquals(1, waiting)
        native.triggers.current = whileCharging
        assertEquals(1, waiting)
    }

    @Test
    fun `the pulse brings back what ended while the phone charges`() {
        native.triggers.current = whileCharging
        native.pulse.minutes = 10
        plugIn()
        newProcess()
        assertEquals(0, waiting)
        // It was set while the service ran.
        native.pulsed(null)
        assertEquals(1, waiting)
        plugIn()
        assertTrue(native.service.isRunning)
    }

    @Test
    fun `a restart or an update does not end the wish either`() {
        for (event in listOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED)) {
            native.triggers.current = whileCharging
            plugIn()
            newProcess()
            SystemReceiver().onReceive(application, Intent(event))
            assertEquals(1, waiting)
        }
        native.triggers.current = NativeServiceTriggers(onBoot = false, whileCharging = false)
        assertEquals(0, waiting)
    }

    /** What the plugin of version 1 left in its preferences. */
    private fun toldVersion1(action: String) {
        val plugin = "com.pravera.flutter_foreground_task"
        application.getSharedPreferences("$plugin.prefs.FOREGROUND_SERVICE_STATUS", Context.MODE_PRIVATE)
            .edit(commit = true) { putString("foregroundServiceAction", "$plugin.action.$action") }
    }

    @Test
    fun `after the update from version 1 the service runs without a visit to the app`() {
        for (action in listOf("api_start", "api_update", "reboot", "restart")) {
            toldVersion1(action)
            newProcess()
            SystemReceiver().onReceive(application, Intent(Intent.ACTION_MY_PACKAGE_REPLACED))
            assertEquals(FcService::class.java.name, shadow.nextStartedService?.component?.className, action)
        }
        // From here on the user of this version has said what they want.
        native.triggers.current = NativeServiceTriggers(onBoot = false, whileCharging = false)
        newProcess()
        SystemReceiver().onReceive(application, Intent(Intent.ACTION_BOOT_COMPLETED))
        assertNull(shadow.nextStartedService)
    }

    @Test
    fun `what was stopped in version 1, or never ran, stays off after the update`() {
        SystemReceiver().onReceive(application, Intent(Intent.ACTION_MY_PACKAGE_REPLACED))
        assertNull(shadow.nextStartedService)
        toldVersion1("api_stop")
        newProcess()
        SystemReceiver().onReceive(application, Intent(Intent.ACTION_MY_PACKAGE_REPLACED))
        assertNull(shadow.nextStartedService)
    }
}
