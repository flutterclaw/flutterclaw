package ai.flutterclaw.fc_native.service

import ai.flutterclaw.fc_native.NativeLaunchKind
import ai.flutterclaw.fc_native.NativeServiceNotice
import ai.flutterclaw.fc_native.NativeTint
import ai.flutterclaw.fc_native.NativeWidgetState
import ai.flutterclaw.fc_native.NoticeAgent
import ai.flutterclaw.fc_native.NoticeTint
import ai.flutterclaw.fc_native.RunPhase
import ai.flutterclaw.fc_native.RunSpec
import ai.flutterclaw.fc_native.core.Settings
import ai.flutterclaw.fc_native.engine.OpenIntents
import ai.flutterclaw.fc_native.notices.NoticeReceiver
import android.Manifest.permission.RECORD_AUDIO
import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
import androidx.core.content.edit
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.DelicateCoroutinesApi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.GlobalScope
import kotlinx.coroutines.async
import org.junit.Test
import org.robolectric.Robolectric.buildService
import org.robolectric.Shadows.shadowOf

/** What the service shows the whole day. */
@OptIn(DelicateCoroutinesApi::class, ExperimentalCoroutinesApi::class)
class ServiceNoticeTest : ServiceBench() {
    private val Notification.title get() = extras.getString(Notification.EXTRA_TITLE)
    private val Notification.text get() = extras.getString(Notification.EXTRA_TEXT)

    /** What the system starts again, without a word from Dart. */
    private fun restarted(): Notification {
        newProcess()
        return assertNotNull(buildService(FcService::class.java, null).create().startCommand(0, 1).get().shown)
    }

    /** The user swipes away what the service shows. */
    private fun swipeAway() {
        val shown = manager.activeNotifications.single { it.id == ServiceNotice.ID }
        val intent = shadowOf(shown.notification.deleteIntent).savedIntent
        manager.cancel(shown.tag, shown.id)
        NoticeReceiver().onReceive(application, intent)
        settle()
    }

    @Test
    fun `it shows the agent and the ways to it, and nothing to stop it`() {
        val service = start()
        assertTrue(native.service.isRunning)
        assertEquals(1, startedEngines)
        assertEquals(FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE, service.foregroundServiceType)
        val notice = assertNotNull(service.shown)
        assertEquals("Lola is here for you", notice.title)
        assertEquals(listOf("Ask", "Talk"), notice.actions.map { it.title })
        val places = notice.actions.map {
            native.openIntents.read(shadowOf(it.actionIntent).savedIntent) as OpenIntents.Target.Place
        }
        assertEquals(listOf(NativeLaunchKind.ASK, NativeLaunchKind.TALK), places.map { it.kind })
        assertEquals(listOf<String?>("phone/lola", "phone/lola"), places.map { it.agentId })
        assertNotNull(notice.contentIntent)
        assertNotNull(notice.getLargeIcon())
        assertEquals(0xFFC52C2A.toInt(), notice.color)
        assertTrue(notice.flags and Notification.FLAG_ONGOING_EVENT != 0)
    }

    @Test
    fun `it makes no sound, shows no time and comes with the least importance there is`() {
        val notice = assertNotNull(start().shown)
        assertFalse(notice.extras.getBoolean(Notification.EXTRA_SHOW_WHEN))
        assertTrue(notice.flags and Notification.FLAG_ONLY_ALERT_ONCE != 0)
        val channel = manager.getNotificationChannel(notice.channelId)
        assertEquals(NotificationManager.IMPORTANCE_LOW, channel.importance)
        assertFalse(channel.canShowBadge())
    }

    @Test
    fun `work and a conversation can be ended, and have no face`() {
        val service = start(busy)
        val notice = assertNotNull(service.shown)
        assertEquals("Stop", notice.actions.single().title)
        assertNull(notice.getLargeIcon())
        native.service.update(words)
        assertNotNull(manager.activeNotifications.single().notification.getLargeIcon())
    }

    @Test
    fun `a lock screen that hides things does not name the routine`() {
        val shown = assertNotNull(start(planned).shown)
        assertEquals("Next: 7:30 · Morning briefing", shown.text)
        assertEquals(planned.text, shown.extras.getString(Notification.EXTRA_BIG_TEXT))
        assertEquals(Notification.VISIBILITY_PRIVATE, shown.visibility)
        assertEquals("Lola is here for you", shown.publicVersion.title)
        assertEquals(words.text, shown.publicVersion.text)
        assertNull(shown.publicVersion.extras.getString(Notification.EXTRA_BIG_TEXT))
        // Without a routine there is nothing to hide.
        native.service.update(words)
        val quiet = manager.activeNotifications.single().notification
        assertEquals(Notification.VISIBILITY_PUBLIC, quiet.visibility)
    }

    @Test
    fun `who swipes it away has peace, and the service goes on`() {
        start()
        swipeAway()
        assertTrue(native.service.isRunning)
        native.service.update(planned)
        GlobalScope.async(Dispatchers.Unconfined) { native.service.start(words) }
        settle()
        assertEquals(0, manager.activeNotifications.size)
        // Work has a notification of its own then, and leaves nothing behind.
        native.runs.show(run("a", "Reads"))
        assertEquals(listOf("run:a"), manager.activeNotifications.map { it.tag })
        native.runs.end(run("a", "Reads"), 0)
        assertEquals(0, manager.activeNotifications.size)
        // It is there again when the service begins anew.
        native.service.stop()
        start(planned)
        assertEquals(planned.text, manager.activeNotifications.single().notification.text)
    }

    @Test
    fun `an open microphone is always seen`() {
        shadow.grantPermissions(RECORD_AUDIO)
        open()
        start()
        swipeAway()
        native.service.update(busy.copy(title = "You are talking to an agent", usesMicrophone = true))
        assertEquals("You are talking to an agent", manager.activeNotifications.single().notification.title)
    }

    @Test
    fun `the same words are not shown twice`() {
        start()
        manager.cancelAll()
        native.service.update(words.copy())
        assertEquals(0, manager.activeNotifications.size)
        native.service.update(planned)
        assertEquals(1, manager.activeNotifications.size)
    }

    @Test
    fun `after the system ended the process it knows its words`() {
        start(planned)
        // Neither is true any more in another process.
        native.service.update(busy)
        native.service.update(words.copy(title = "Your agents are paused", isLasting = false))
        val shown = restarted()
        assertEquals("Lola is here for you", shown.title)
        // The phone may have been off when the routine was due.
        assertEquals(words.text, shown.text)
        assertEquals(listOf("Ask", "Talk"), shown.actions.map { it.title })
        assertNotNull(shown.getLargeIcon())
        assertEquals(0xFFC52C2A.toInt(), shown.color)
        assertTrue(native.service.isRunning)
        assertEquals(2, startedEngines)
    }

    @Test
    fun `after an update the words of the earlier version are gone`() {
        Settings(application).preferences.edit(commit = true) {
            putString("service.title", "Your agents can be reached")
            putString("service.text", "You can stop this at any time.")
            putString("service.stop", "Stop")
        }
        val plain = restarted()
        assertEquals("Your agent is available", plain.text)
        assertNull(plain.actions)
        assertFalse(Settings(application).preferences.contains("service.text"))
        // The widget knew the agent already in that version.
        native.widget.update(
            NativeWidgetState(
                title = "Lola",
                line = "",
                waiting = 0,
                askLabel = "Ask",
                talkLabel = "Talk",
                orbColors = words.orbColors,
                accent = NativeTint(0xFFC52C2A, 0xFFFD8378),
                attention = NativeTint(0, 0),
            ),
        )
        val known = restarted()
        assertEquals("Lola", known.title)
        assertEquals(listOf("Ask", "Talk"), known.actions.map { it.title })
        assertNotNull(known.getLargeIcon())
    }

    @Test
    fun `agents that are paused keep the last face`() {
        start()
        newProcess()
        val service = buildService(FcService::class.java, null).create().startCommand(0, 1).get()
        assertNotNull(service.shown)
        native.service.update(
            NativeServiceNotice(
                title = "Your agents are paused",
                text = "",
                usesMicrophone = false,
                isLasting = false,
                orbColors = emptyList(),
            ),
        )
        val paused = manager.activeNotifications.single().notification
        assertEquals("Your agents are paused", paused.title)
        assertNotNull(paused.getLargeIcon())
        assertNull(paused.actions)
    }

    @Test
    fun `it shows the work of an agent, and nothing else does`() {
        fun texts() = manager.activeNotifications
            .associate { it.tag to it.notification.extras.getString(Notification.EXTRA_TEXT) }
        // It began before the service did.
        native.runs.show(run("a", "Reads"))
        assertEquals(mapOf<String?, String?>("run:a" to "Reads"), texts())
        val service = start(planned)
        assertEquals(mapOf<String?, String?>(null to "Reads"), texts())
        val shown = manager.activeNotifications.single().notification
        // A lock screen that hides what is private shows the agent, and not what comes next.
        assertEquals(words.text, shown.publicVersion?.text)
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
