package ai.flutterclaw.fc_native.engine

import ai.flutterclaw.fc_native.Launched
import ai.flutterclaw.fc_native.NativeLaunchKind
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.TestActivity
import ai.flutterclaw.fc_native.UiAttached
import ai.flutterclaw.fc_native.Unreadable
import ai.flutterclaw.fc_native.network.LinkActivity
import ai.flutterclaw.fc_native.sent
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Robolectric.buildActivity
import org.robolectric.annotation.Config

class EngineTest : PhoneTest() {
    private fun place(kind: NativeLaunchKind, agent: String? = null) =
        native.openIntents.intent(OpenIntents.Target.Place(kind, agent, null))

    @Test
    fun `an activity uses the engine that a service started and leaves it running`() {
        val engine = native.engine.start()
        val first = open()
        assertSame(engine, first.get().engine)
        first.pause().stop().destroy()
        val second = open()
        assertSame(engine, second.get().engine)
        assertEquals(1, startedEngines)
        assertEquals(0, destroyedEngines)
    }

    @Test
    fun `the window comes and goes`() {
        val events = listen(native.events.events)
        val activity = buildActivity(TestActivity::class.java)
        activity.create()
        assertTrue(native.ui.isAttached)
        assertFalse(native.ui.isForeground)
        activity.start().resume()
        assertTrue(native.ui.isForeground)
        activity.pause().stop()
        assertTrue(native.ui.isAttached)
        assertFalse(native.ui.isForeground)
        activity.destroy()
        assertFalse(native.ui.isAttached)
        assertEquals(listOf(true, false), events.heard.filterIsInstance<UiAttached>().map { it.isAttached })
    }

    @Test
    fun `a rotation changes nothing`() {
        val events = listen(native.events.events)
        val activity = open()
        val turned = Configuration(application.resources.configuration)
        turned.orientation = Configuration.ORIENTATION_LANDSCAPE
        activity.configurationChange(turned)
        assertTrue(native.ui.isForeground)
        assertEquals(1, events.heard.filterIsInstance<UiAttached>().size)
        assertEquals(1, startedEngines)
    }

    @Test
    fun `a second activity that takes over leaves no gap`() {
        val first = open()
        val events = listen(native.events.events)
        first.pause()
        val second = open()
        first.stop().destroy()
        assertTrue(native.ui.isForeground && native.ui.isAttached)
        assertSame(second.get(), native.ui.activity)
        // The one that waited for a listener, and none after it.
        assertEquals(1, events.heard.filterIsInstance<UiAttached>().size)
    }

    @Test
    fun `a launch waits for Dart, later ones are events`() {
        open(place(NativeLaunchKind.ASK, "lola"))
            .newIntent(place(NativeLaunchKind.TALK))
        val events = listen(native.events.events)
        val launch = assertNotNull(native.launches.take())
        assertEquals(NativeLaunchKind.ASK to "lola", launch.kind to launch.agentId)
        assertNull(native.launches.take())
        native.launches.open(place(NativeLaunchKind.INBOX))
        assertEquals(
            listOf(NativeLaunchKind.TALK, NativeLaunchKind.INBOX),
            events.heard.filterIsInstance<Launched>().map { it.launch.kind },
        )
    }

    @Test
    fun `a launch that waits is not overtaken`() {
        native.launches.open(place(NativeLaunchKind.ASK))
        // Dart listens already, and has not asked yet what it was opened for.
        val events = listen(native.events.events)
        native.launches.open(place(NativeLaunchKind.TALK))
        assertEquals(emptyList(), events.heard.filterIsInstance<Launched>())
        assertEquals(NativeLaunchKind.ASK, native.launches.take()?.kind)
        settle()
        assertEquals(listOf(NativeLaunchKind.TALK), events.heard.filterIsInstance<Launched>().map { it.launch.kind })
    }

    @Test
    @Config(sdk = [28, 31, 33, 36])
    fun `an intent that nobody can read opens the app and no more`() {
        val broken = Intent(Intent.ACTION_SEND).setType("text/plain")
            .putExtra(Intent.EXTRA_STREAM, Unreadable())
            .putExtra("zzz", Unreadable())
        val activity = open(broken.sent())
        awaitLaunch()
        assertNull(native.launches.take())
        // Under a name of ours.
        activity.newIntent(place(NativeLaunchKind.TALK).putExtra("key", Unreadable()).sent())
        awaitLaunch()
        assertNull(native.launches.take())
        assertTrue(native.ui.isForeground)
    }

    @Test
    fun `other apps cannot choose what opens`() {
        val forged = place(NativeLaunchKind.TALK).putExtra("key", "guess")
        open(forged)
        assertNull(native.launches.take())
    }

    @Test
    fun `an intent counts once`() {
        // Android starts the activity again with the same intent from the list of recent apps.
        val old = place(NativeLaunchKind.TALK).addFlags(Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY)
        open(old)
        assertNull(native.launches.take())
    }

    @Test
    fun `flutter's own extras have no effect`() {
        val intent = Intent().putExtra("route", "/evil").putExtra("cached_engine_id", "x")
            .putExtra("destroy_engine_with_activity", true)
        val activity = open(intent).get()
        assertEquals(listOf("/", null, false), activity.choices)
    }

    @Test
    fun `text and links from other apps`() {
        val share = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, "Hello")
        native.launches.open(share)
        awaitLaunch()
        val launch = assertNotNull(native.launches.take())
        assertEquals(NativeLaunchKind.SHARE to "Hello", launch.kind to launch.text)
        native.launches.openLink("flutterclaw://pair?code=1")
        assertEquals(NativeLaunchKind.LINK, native.launches.take()?.kind)
    }

    @Test
    fun `links to the app and codes of computers find it`() {
        for (link in listOf("flutterclaw://inbox", "oc-pair://eyJ1cmwiOiJ3czovL2EifQ", "oc-pair:abc")) {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(link)).addCategory(Intent.CATEGORY_BROWSABLE)
            val found = application.packageManager.queryIntentActivities(intent, 0).map { it.activityInfo.name }
            assertEquals(listOf(LinkActivity::class.java.name), found, link)
            buildActivity(LinkActivity::class.java, intent).create()
            assertEquals(link, native.launches.take()?.uri)
        }
    }

    private fun awaitLaunch() = repeat(50) {
        Thread.sleep(10)
        settle()
    }
}
