package ai.flutterclaw.fc_native.service

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.NativeServiceNotice
import ai.flutterclaw.fc_native.NativeServiceStartReason
import ai.flutterclaw.fc_native.NativeServiceStop
import ai.flutterclaw.fc_native.NativeServiceTriggers
import ai.flutterclaw.fc_native.NoticeAgent
import ai.flutterclaw.fc_native.NoticeTint
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.RunPhase
import ai.flutterclaw.fc_native.RunSpec
import ai.flutterclaw.fc_native.ServiceStopped
import ai.flutterclaw.fc_native.background.SystemReceiver
import ai.flutterclaw.fc_native.core.Settings
import ai.flutterclaw.fc_native.notices.Channels
import android.Manifest.permission.RECORD_AUDIO
import android.app.Notification
import android.app.NotificationManager
import android.content.ComponentName
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
import android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
import java.time.Duration
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.DelicateCoroutinesApi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.GlobalScope
import kotlinx.coroutines.async
import org.junit.Test
import org.robolectric.Robolectric.buildService
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@OptIn(DelicateCoroutinesApi::class, ExperimentalCoroutinesApi::class)
class ServiceTest : PhoneTest() {
    private val words = NativeServiceNotice("Lola", "Is there for you", "Stop", usesMicrophone = false)

    /** Robolectric only writes down that a service was asked for. */
    private fun start(notice: NativeServiceNotice = words): FcService {
        val asked = GlobalScope.async(Dispatchers.Unconfined, CoroutineStart.UNDISPATCHED) {
            native.service.start(notice)
        }
        val intent = assertNotNull(shadow.nextStartedService)
        val service = buildService(FcService::class.java, intent).create().startCommand(0, 1).get()
        settle()
        asked.getCompletionExceptionOrNull()?.let { throw it }
        assertTrue(asked.isCompleted)
        return service
    }

    private val FcService.shown: Notification? get() = shadowOf(this).lastForegroundNotification

    @Test
    fun `it shows who works and how to stop it`() {
        val service = start()
        assertTrue(native.service.isRunning)
        assertEquals(1, startedEngines)
        assertEquals(FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE, service.foregroundServiceType)
        val notice = assertNotNull(service.shown)
        assertEquals("Lola", notice.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Stop", notice.actions.single().title)
        assertNotNull(notice.contentIntent)
        assertTrue(notice.flags and Notification.FLAG_ONGOING_EVENT != 0)
    }

    @Test
    fun `opened up it says more, but not on the lock screen and not after a restart`() {
        val shown = assertNotNull(start(words.copy(details = "On since 5 Oct")).shown)
        assertEquals("Is there for you", shown.extras.getString(Notification.EXTRA_TEXT))
        assertEquals("On since 5 Oct", shown.extras.getString(Notification.EXTRA_BIG_TEXT))
        assertEquals(Notification.VISIBILITY_PRIVATE, shown.visibility)
        assertNull(shown.publicVersion.extras.getString(Notification.EXTRA_BIG_TEXT))
        assertEquals("Lola", shown.publicVersion.extras.getString(Notification.EXTRA_TITLE))
        newProcess()
        val service = buildService(FcService::class.java, null).create().startCommand(0, 1).get()
        assertNull(service.shown?.extras?.getString(Notification.EXTRA_BIG_TEXT))
    }

    @Test
    fun `the user stops it from the notification`() {
        val events = listen(native.events.events)
        val service = start()
        service.onStartCommand(Intent(FcService.ACTION_STOP), 0, 2)
        assertFalse(native.service.isRunning)
        assertTrue(shadowOf(service).isStoppedBySelf)
        service.onDestroy()
        assertEquals(listOf(NativeServiceStop.USER), events.heard.filterIsInstance<ServiceStopped>().map { it.by })
    }

    @Test
    fun `the system ends it`() {
        val events = listen(native.events.events)
        start().onTimeout(1, 0)
        assertEquals(listOf(NativeServiceStop.SYSTEM), events.heard.filterIsInstance<ServiceStopped>().map { it.by })
    }

    @Test
    fun `it goes on when the window is swiped away`() {
        val service = start()
        service.onTaskRemoved(null)
        assertTrue(native.service.isRunning)
    }

    @Test
    fun `after the system ended the process it knows its words`() {
        start()
        newProcess()
        val service = buildService(FcService::class.java, null).create().startCommand(0, 1).get()
        assertEquals("Lola", service.shown?.extras?.getString(Notification.EXTRA_TITLE))
        assertTrue(native.service.isRunning)
        assertEquals(2, startedEngines)
    }

    @Test
    fun `a call keeps the microphone when the words change after the user has left`() {
        shadow.grantPermissions(RECORD_AUDIO)
        val talking = words.copy(usesMicrophone = true)
        val activity = open()
        val service = start(talking)
        activity.pause().stop()
        settle()
        val again = GlobalScope.async(Dispatchers.Unconfined, CoroutineStart.UNDISPATCHED) {
            native.service.start(talking.copy(title = "Working"))
        }
        assertNull(again.getCompletionExceptionOrNull())
        assertEquals("Working", service.shown?.extras?.getString(Notification.EXTRA_TITLE))
        assertEquals(
            FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE or FOREGROUND_SERVICE_TYPE_MICROPHONE,
            service.foregroundServiceType,
        )
    }

    @Test
    fun `the microphone needs the permission and the window`() {
        val service = start()
        val talking = words.copy(usesMicrophone = true)
        assertEquals("permission", assertFailsWith<NativeError> { native.service.update(talking) }.code)
        shadow.grantPermissions(RECORD_AUDIO)
        assertEquals("background", assertFailsWith<NativeError> { native.service.update(talking) }.code)
        assertEquals(FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE, service.foregroundServiceType)

        open()
        native.service.update(talking)
        assertEquals(
            FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE or FOREGROUND_SERVICE_TYPE_MICROPHONE,
            service.foregroundServiceType,
        )
        native.service.update(words)
        assertEquals(FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE, service.foregroundServiceType)
    }

    @Test
    fun `a stop overtakes the start`() {
        val asked = GlobalScope.async(Dispatchers.Unconfined) { native.service.start(words) }
        native.service.stop()
        val service = buildService(FcService::class.java, shadow.nextStartedService).create().startCommand(0, 1).get()
        settle()
        assertEquals("cancelled", (asked.getCompletionExceptionOrNull() as NativeError).code)
        assertTrue(shadowOf(service).isStoppedBySelf)
        assertFalse(native.service.isRunning)
        assertNotNull(service.shown)
    }

    @Test
    fun `whoever changes their mind twice gets the service`() {
        val asked = List(2) { round ->
            GlobalScope.async(Dispatchers.Unconfined) { native.service.start(words) }
                .also { if (round == 0) native.service.stop() }
        }
        buildService(FcService::class.java, shadow.nextStartedService).create().startCommand(0, 1)
        settle()
        assertEquals(listOf(null, null), asked.map { it.getCompletionExceptionOrNull() })
        assertTrue(native.service.isRunning)
    }

    @Test
    fun `when Android never starts it, the next request asks again`() {
        val first = GlobalScope.async(Dispatchers.Main.immediate) { native.service.start(words) }
        val late = assertNotNull(shadow.nextStartedService)
        pass(Duration.ofSeconds(11))
        assertEquals("failed", (first.getCompletionExceptionOrNull() as NativeError).code)
        // It comes after all, and nobody expects it any more.
        val service = buildService(FcService::class.java, late).create().startCommand(0, 1).get()
        assertTrue(shadowOf(service).isStoppedBySelf)
        assertFalse(native.service.isRunning)
        start()
        assertTrue(native.service.isRunning)
    }

    @Test
    fun `after a boot it starts only if the user wants that`() {
        val boot = Intent(Intent.ACTION_BOOT_COMPLETED)
        val receiver = ai.flutterclaw.fc_native.background.SystemReceiver()
        receiver.onReceive(application, boot)
        assertNull(shadow.nextStartedService)
        native.triggers.current = NativeServiceTriggers(onBoot = true, whileCharging = false)
        newProcess()
        receiver.onReceive(application, boot)
        assertEquals(FcService::class.java.name, shadow.nextStartedService?.component?.className)
    }

    @Test
    fun `after a stop neither a restart nor an update starts it before the app is opened`() {
        native.triggers.current = NativeServiceTriggers(onBoot = true, whileCharging = false)
        start().onStartCommand(Intent(FcService.ACTION_STOP), 0, 2)
        shadow.clearStartedServices()
        for (event in listOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED)) {
            newProcess()
            SystemReceiver().onReceive(application, Intent(event))
            assertNull(shadow.nextStartedService, event)
        }
        open().pause().stop()
        newProcess()
        SystemReceiver().onReceive(application, Intent(Intent.ACTION_BOOT_COMPLETED))
        assertNotNull(shadow.nextStartedService)
    }

    @Test
    fun `a start that Android drops without a word counts as refused`() {
        // As it does to an app whose background work the user has restricted.
        val restricted = object : ContextWrapper(application) {
            override fun startForegroundService(service: Intent): ComponentName? = null
        }
        val settings = Settings(application)
        val notice = ServiceNotice(application, settings, native.openIntents, Channels(application))
        val service = ServiceController(
            restricted, notice, native.engine, native.ui, native.events, native.serviceLog,
        )
        repeat(2) { assertFalse(service.startFromBackground(NativeServiceStartReason.PULSE)) }
    }

    @Test
    fun `phones that only seem to switch off start it as well`() {
        for (action in listOf(
            "android.intent.action.QUICKBOOT_POWERON",
            "com.htc.intent.action.QUICKBOOT_POWERON",
        )) {
            native.triggers.current = NativeServiceTriggers(onBoot = true, whileCharging = false)
            newProcess()
            application.sendBroadcast(Intent(action).setPackage(application.packageName))
            settle()
            assertNotNull(shadow.nextStartedService, action)
        }
    }

    @Test
    @Config(sdk = [26, 28, 31, 34])
    fun `it runs on older phones`() {
        val service = start()
        assertTrue(native.service.isRunning)
        assertNotNull(service.shown)
        native.service.stop()
        assertTrue(shadowOf(service).isStoppedBySelf)
    }

    @Test
    fun `it shows the work of an agent, and nothing else does`() {
        val manager = application.getSystemService(NotificationManager::class.java)
        fun texts() = manager.activeNotifications
            .associate { it.tag to it.notification.extras.getString(Notification.EXTRA_TEXT) }
        // It began before the service did.
        native.runs.show(run("a", "Reads"))
        assertEquals(mapOf<String?, String?>("run:a" to "Reads"), texts())
        val service = start()
        assertEquals(mapOf<String?, String?>(null to "Reads"), texts())
        val shown = manager.activeNotifications.single().notification
        // A lock screen that hides what is private still says what the app does.
        assertEquals("Is there for you", shown.publicVersion?.extras?.getString(Notification.EXTRA_TEXT))
        // Another one has its own, and takes the place when the first is over.
        native.runs.show(run("b", "Writes"))
        assertEquals(mapOf(null to "Reads", "run:b" to "Writes"), texts())
        native.runs.end(run("a", "Reads"), 0)
        assertEquals(mapOf<String?, String?>(null to "Writes"), texts())
        // New words of the service wait until nothing is going on.
        native.service.update(words.copy(text = "Is still there"))
        assertEquals(mapOf<String?, String?>(null to "Writes"), texts())
        native.runs.end(run("b", "Writes"), 0)
        assertEquals(mapOf<String?, String?>(null to "Is still there"), texts())
        // The work goes on when the service ends.
        native.runs.show(run("c", "Thinks"))
        service.onStartCommand(Intent(FcService.ACTION_STOP), 0, 2)
        assertEquals("Thinks", texts()["run:c"])
    }

    private fun run(id: String, step: String) = RunSpec(
        id = id,
        agent = NoticeAgent("lola", "Lola", null, 0xFF445566),
        title = "Work",
        step = step,
        phase = RunPhase.WORKING,
        startedAtMillis = 1,
        tint = NoticeTint(0xFF112233, 0xFFAABBCC),
        orbColors = emptyList(),
        buttons = emptyList(),
        payload = "",
    )
}
