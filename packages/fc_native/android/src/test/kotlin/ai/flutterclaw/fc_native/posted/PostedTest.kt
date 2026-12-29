package ai.flutterclaw.fc_native.posted

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.PostedAccess
import ai.flutterclaw.fc_native.PostedArrived
import ai.flutterclaw.fc_native.Unreadable
import ai.flutterclaw.fc_native.sent
import android.app.Notification
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Process
import android.os.UserHandle
import android.provider.Settings
import android.service.notification.StatusBarNotification
import java.time.Duration
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.runBlocking
import org.junit.Test
import org.robolectric.Robolectric.buildService
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

class PostedTest : PhoneTest() {
    private val component = ComponentName(application, PostedListener::class.java)

    /** The app declares the service, and only in one of its editions. */
    private fun include() = shadowOf(application.packageManager).addServiceIfNotPresent(component)

    private fun allow() {
        include()
        Settings.Secure.putString(
            application.contentResolver,
            "enabled_notification_listeners",
            "other/.Listener:" + component.flattenToString(),
        )
    }

    private fun posted(packageName: String, id: Int, title: String, flags: Int = 0, extras: Bundle? = null, opens: PendingIntent? = null): StatusBarNotification {
        val notification = Notification.Builder(application, "c").setContentTitle(title).setGroup("g")
            .setContentIntent(opens).build()
        notification.flags = notification.flags or flags
        extras?.let { notification.extras = it }
        // The constructor for tests is hidden.
        val arguments = listOf(
            String::class.java to packageName,
            String::class.java to packageName,
            Int::class.java to id,
            String::class.java to null,
            Int::class.java to 10_000,
            Int::class.java to 1,
            Int::class.java to 0,
            Notification::class.java to notification,
            UserHandle::class.java to Process.myUserHandle(),
            Long::class.java to 5L,
        )
        return StatusBarNotification::class.java
            .getConstructor(*arguments.map { it.first }.toTypedArray())
            .newInstance(*arguments.map { it.second }.toTypedArray())
    }

    @Test
    fun `an edition without the service cannot read them`() {
        assertEquals(PostedAccess.UNSUPPORTED, native.posted.access())
        assertEquals("unsupported", assertFailsWith<NativeError> { native.posted.openAccessSettings() }.code)
    }

    @Test
    fun `without access it says so`() = runBlocking<Unit> {
        include()
        assertEquals(PostedAccess.OFF, native.posted.access())
        assertEquals("off", assertFailsWith<NativeError> { native.posted.list() }.code)
        allow()
        assertEquals(PostedAccess.ON, native.posted.access())
    }

    @Test
    fun `only somebody who listens hears of notifications, and never of ours`() {
        allow()
        val listener = buildService(PostedListener::class.java).create().get()
        listener.onListenerConnected()
        listener.onNotificationPosted(posted("mail", 1, "lost"))
        val events = listen(native.posted.events())
        listener.onNotificationPosted(posted("mail", 2, "Ana"))
        listener.onNotificationPosted(posted("mail", 3, "3 new", Notification.FLAG_GROUP_SUMMARY))
        listener.onNotificationPosted(posted(application.packageName, 4, "ours"))
        val arrived = events.heard.filterIsInstance<PostedArrived>().single().notice
        assertEquals("Ana", arrived.title)
        assertFalse(arrived.canReply)
        assertTrue(arrived.canDismiss)
    }

    @Test
    @Config(sdk = [28, 31, 33, 36])
    fun `a notification that cannot be read as a whole does no harm`() {
        allow()
        val listener = buildService(PostedListener::class.java).create().get()
        listener.onListenerConnected()
        val events = listen(native.posted.events())
        val extras = Bundle().apply {
            putParcelable(Notification.EXTRA_SUB_TEXT, Unreadable())
            putParcelable("other.app", Unreadable())
        }
        listener.onNotificationPosted(posted("mail", 1, "Ana", extras = extras.sent()))
        listener.onNotificationPosted(posted("mail", 2, "Ben"))
        val notices = events.heard.filterIsInstance<PostedArrived>().map { it.notice }
        assertEquals(listOf(null, "Ben"), notices.map { it.title })
        assertEquals("mail", notices.first().packageName)
    }

    /** The system never says that it has dropped the start of an activity. */
    @Test
    @Config(sdk = [28, 29, 33, 36])
    fun `another app only opens from ours, and says so`() = runBlocking<Unit> {
        allow()
        val listener = buildService(PostedListener::class.java).create().get()
        listener.onListenerConnected()
        val flags = PendingIntent.FLAG_IMMUTABLE
        val page = PendingIntent.getActivity(application, 1, Intent("mail.page"), flags)
        val work = PendingIntent.getBroadcast(application, 2, Intent("mail.work"), flags)
        val mail = posted("mail", 1, "Ana", opens = page)
        val sync = posted("mail", 2, "Sync", opens = work)
        listOf(mail, sync).forEach { shadowOf(listener).addActiveNotification(it) }

        if (Build.VERSION.SDK_INT >= 29) {
            assertEquals("background", assertFailsWith<NativeError> { native.posted.open(mail.key) }.code)
            assertNull(shadow.nextStartedActivity)
        }
        // What shows nothing works from anywhere. Only since Android 12 the app can see that.
        if (Build.VERSION.SDK_INT >= 31) native.posted.open(sync.key)

        val activity = open()
        native.posted.open(mail.key)
        assertEquals("mail.page", shadow.nextStartedActivity.action)
        activity.pause().stop()
    }

    @Test
    fun `a listener that the system does not connect is not a failure without a reason`() {
        allow()
        val asked = listen(flow { emit(runCatching { native.posted.list() }) })
        pass(Duration.ofSeconds(6))
        assertEquals("off", (asked.heard.single().exceptionOrNull() as NativeError).code)
        assertEquals(PostedAccess.ON, native.posted.access())
    }
}
