package ai.flutterclaw.fc_native.posted

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.PostedAccess
import ai.flutterclaw.fc_native.PostedArrived
import android.app.Notification
import android.content.ComponentName
import android.os.Process
import android.os.UserHandle
import android.provider.Settings
import android.service.notification.StatusBarNotification
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import org.junit.Test
import org.robolectric.Robolectric.buildService
import org.robolectric.Shadows.shadowOf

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

    private fun posted(packageName: String, id: Int, title: String, flags: Int = 0): StatusBarNotification {
        val notification = Notification.Builder(application, "c").setContentTitle(title).setGroup("g").build()
        notification.flags = notification.flags or flags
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
}
