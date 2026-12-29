package ai.flutterclaw.fc_native.notices

import ai.flutterclaw.fc_native.NoticeAgent
import ai.flutterclaw.fc_native.NoticeButton
import ai.flutterclaw.fc_native.NoticeOpened
import ai.flutterclaw.fc_native.NoticePressed
import ai.flutterclaw.fc_native.NoticeSpec
import ai.flutterclaw.fc_native.NoticeTopic
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.TestActivity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.RemoteInput
import android.content.Intent
import android.os.Bundle
import java.time.Duration
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Robolectric.buildActivity
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

class NoticesTest : PhoneTest() {
    private val manager = application.getSystemService(NotificationManager::class.java)
    private val lola = NoticeAgent("lola", "Lola", listOf(0xFF7FB2FF, 0xFF6A4BE0, 0xFF2A1466), 0xFF445566)
    private val allow = NoticeButton("allow", "Allow", isDestructive = false, needsUnlock = true, opensApp = false)
    private val reply = NoticeButton("reply", "Reply", isDestructive = false, needsUnlock = false, "Answer Lola", opensApp = false)

    private fun spec(id: String = "n1", buttons: List<NoticeButton> = listOf(allow, reply), thread: String? = null) =
        NoticeSpec(
            id = id,
            topic = NoticeTopic.APPROVALS,
            title = "May I?",
            body = "Send the mail to Ana",
            hiddenText = "Lola has a question",
            agent = lola,
            threadId = thread,
            buttons = buttons,
            payload = "{\"id\":\"$id\"}",
            isSilent = false,
            expiresInSeconds = 60,
            atMillis = 1_000,
        )

    private fun shown(id: String) = manager.activeNotifications.find { it.tag == "notice:$id" }?.notification

    @Test
    @Suppress("DEPRECATION") // The other way to read them needs Android 13.
    fun `a message of an agent`() {
        native.notices.show(spec())
        val notice = assertNotNull(shown("n1"))
        assertEquals("fc.approvals", notice.channelId)
        assertEquals("agent.lola", notice.shortcutId)
        assertTrue("Send the mail to Ana" in Notification.MessagingStyle.Message
            .getMessagesFromBundleArray(notice.extras.getParcelableArray(Notification.EXTRA_MESSAGES))
            .single().text.toString())
        assertEquals(60_000, notice.timeoutAfter)
        assertEquals(listOf("Allow", "Reply"), notice.actions.map { it.title })
        assertTrue(notice.actions[0].isAuthenticationRequired)
        // The lock screen only shows that there is something.
        val hidden = assertNotNull(notice.publicVersion).extras
        assertEquals("Lola has a question", hidden.getString(Notification.EXTRA_TITLE))
        assertNull(hidden.getString(Notification.EXTRA_TEXT))
    }

    @Test
    fun `a problem has a channel of its own that makes a sound`() {
        native.notices.show(spec().copy(topic = NoticeTopic.PROBLEMS))
        val problems = manager.getNotificationChannel(assertNotNull(shown("n1")).channelId)
        assertEquals("Problems", problems.name)
        assertEquals(NotificationManager.IMPORTANCE_DEFAULT, problems.importance)
        assertTrue(problems.canShowBadge())
        val status = manager.getNotificationChannel(Channels(application).ensureStatus())
        assertEquals("What agents do now", status.name)
        assertEquals(NotificationManager.IMPORTANCE_LOW, status.importance)
        assertFalse(status.canShowBadge())
    }

    @Test
    fun `the channels of version 1 go, except below a notice that is still there`() {
        val old = listOf("flutterclaw_foreground", "flutterclaw_messages", "flutterclaw_reminders")
        manager.createNotificationChannels(
            old.map { NotificationChannel(it, it, NotificationManager.IMPORTANCE_DEFAULT) },
        )
        fun left() = manager.notificationChannels.map { it.id }.filter { it in old }
        val unread = Notification.Builder(application, "flutterclaw_reminders")
            .setSmallIcon(android.R.drawable.ic_dialog_info).build()
        manager.notify(7, unread)
        Channels(application).set(emptyList())
        assertEquals(listOf("flutterclaw_reminders"), left())
        manager.cancel(7)
        Channels(application).set(emptyList())
        assertEquals(emptyList(), left())
    }

    @Test
    fun `an approval while the app is dead arrives until it is confirmed`() {
        native.notices.show(spec())
        val press = shown("n1")!!.actions[0].actionIntent
        newProcess()
        press.send()
        settle()
        assertEquals(1, startedEngines)
        // Nobody can press twice.
        assertNull(shown("n1"))
        // The system ends the process again before Dart was ready.
        newProcess()
        val event = listen(native.noticeEvents.events).heard.single() as NoticePressed
        assertEquals(NoticePressed(event.receipt, "n1", "allow", null, "{\"id\":\"n1\"}"), event)
        // It ends it once more, before the answer was sent.
        newProcess()
        assertEquals(listOf<Any>(event), listen(native.noticeEvents.events).heard)
        native.noticeEvents.confirm(event.receipt)
        newProcess()
        assertEquals(emptyList(), listen(native.noticeEvents.events).heard)
    }

    @Test
    fun `a button pressed while Dart listens is kept as well`() {
        native.notices.show(spec())
        val events = listen(native.noticeEvents.events)
        shown("n1")!!.actions[0].actionIntent.send()
        settle()
        val event = events.heard.single()
        // Dart was started again within the same process.
        assertEquals(listOf(event), listen(native.noticeEvents.events).heard)
        newProcess()
        assertEquals(listOf(event), listen(native.noticeEvents.events).heard)
        // It may be what ends the app each time.
        newProcess()
        assertEquals(emptyList(), listen(native.noticeEvents.events).heard)
    }

    @Test
    fun `a typed answer`() {
        native.notices.show(spec())
        val action = shown("n1")!!.actions[1]
        val filled = Intent()
        RemoteInput.addResultsToIntent(
            action.remoteInputs,
            filled,
            Bundle().apply { putCharSequence(action.remoteInputs.single().resultKey, "Yes, do") },
        )
        val events = listen(native.noticeEvents.events)
        assertTrue(OpenQuestions.areShown(application))
        action.actionIntent.send(application, 0, filled)
        settle()
        assertEquals("Yes, do", (events.heard.single() as NoticePressed).text)
        assertFalse(OpenQuestions.areShown(application))
        // It stays with the answer, and the wheel in the text field stops.
        val after = assertNotNull(shown("n1"))
        assertTrue(after.actions.isNullOrEmpty())
        assertEquals("Yes, do", after.extras.getCharSequenceArray(Notification.EXTRA_REMOTE_INPUT_HISTORY)?.single())
    }

    @Test
    @Config(sdk = [28])
    fun `before Android 12 a sensitive button goes through the lock by an activity`() {
        native.notices.show(spec())
        val press = shown("n1")!!.actions[0].actionIntent
        assertTrue(shadowOf(press).isActivity)
        press.send()
        val started = shadow.nextStartedActivity
        assertEquals(NoticeButtonActivity::class.java.name, started.component?.className)
        buildActivity(NoticeButtonActivity::class.java, started).create()
        val events = listen(native.noticeEvents.events)
        assertEquals("allow", (events.heard.single() as NoticePressed).buttonId)
    }

    @Test
    fun `a button for the app does what a tap does and answers nothing`() {
        native.notices.show(spec(buttons = listOf(allow.copy(opensApp = true))))
        val events = listen(native.noticeEvents.events)
        shown("n1")!!.actions.single().actionIntent.send()
        settle()
        val intent = shadow.nextStartedActivity
        assertEquals(TestActivity::class.java.name, intent.component?.className)
        open(intent)
        settle()
        assertEquals(listOf<Any>(NoticeOpened("n1", "{\"id\":\"n1\"}")), events.heard)
    }

    @Test
    fun `a tap opens the app and says which notice it was`() {
        native.notices.show(spec())
        shown("n1")!!.contentIntent.send()
        val intent = shadow.nextStartedActivity
        assertEquals(TestActivity::class.java.name, intent.component?.className)
        open(intent)
        assertEquals(listOf(NoticeOpened("n1", "{\"id\":\"n1\"}")), listen(native.noticeEvents.events).heard)
        assertNull(native.launches.take())
    }

    @Test
    fun `notices of one chat are a group that goes with its last member`() {
        native.notices.show(spec("a", thread = "t"))
        assertEquals(1, manager.activeNotifications.size)
        native.notices.show(spec("b", thread = "t"))
        native.notices.show(spec("c", thread = "other"))
        val summary = assertNotNull(manager.activeNotifications.find { it.tag == "thread:t" }).notification
        assertTrue(summary.flags and Notification.FLAG_GROUP_SUMMARY != 0)
        native.notices.dismiss("a")
        native.notices.dismiss("b")
        assertEquals(listOf("notice:c"), manager.activeNotifications.map { it.tag })
        native.notices.show(spec("a", thread = "t"))
        native.notices.show(spec("b", thread = "t"))
        native.notices.dismissThread("t")
        assertEquals(listOf("notice:c"), manager.activeNotifications.map { it.tag })
    }

    @Test
    fun `it fails when the user turned notifications off`() {
        shadowOf(manager).setNotificationsEnabled(false)
        assertEquals("permission", assertFailsWith<ai.flutterclaw.fc_native.NativeError> {
            native.notices.show(spec())
        }.code)
    }

    @Test
    @Config(sdk = [26, 31, 34])
    fun `it works on older phones`() {
        native.notices.show(spec(thread = "t"))
        assertEquals(2, assertNotNull(shown("n1")).actions.size)
        pass(Duration.ofSeconds(1))
    }

    @Test
    fun `a group ends also with a button, and with a member that Android took away`() {
        native.notices.show(spec("a", thread = "t"))
        native.notices.show(spec("b", thread = "t"))
        shown("a")!!.actions[0].actionIntent.send()
        shown("b")!!.actions[0].actionIntent.send()
        settle()
        assertEquals(emptyList(), manager.activeNotifications.map { it.tag })

        native.notices.show(spec("a", thread = "t"))
        native.notices.show(spec("b", thread = "t"))
        // Their time is over.
        manager.cancel("notice:a", Notices.ID)
        manager.cancel("notice:b", Notices.ID)
        native.notices.dismiss("b")
        assertEquals(emptyList(), manager.activeNotifications.map { it.tag })
    }

    @Test
    fun `a question finds a place among many old notices`() {
        // One after the other: the clock of a test stands still, and the age decides what goes.
        fun show(spec: NoticeSpec) {
            native.notices.show(spec)
            pass(Duration.ofMillis(1))
        }
        show(spec("first"))
        for (number in 1..60) show(spec("news$number", buttons = emptyList()))
        show(spec("last"))
        assertNotNull(shown("first"))
        assertNotNull(shown("last"))
        assertNotNull(shown("news60"))
        assertNull(shown("news1"))
        // Android would silently drop the fifty-first.
        assertTrue(manager.activeNotifications.size < 50)
    }

    @Test
    fun `a notice that changes does not push out another one`() {
        for (number in 1..60) native.notices.show(spec("question$number"))
        val before = manager.activeNotifications.map { it.tag }.toSet()
        native.notices.show(spec("question60"))
        assertEquals(before, manager.activeNotifications.map { it.tag }.toSet())
    }
}
