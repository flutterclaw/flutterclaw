package ai.flutterclaw.fc_native.playing

import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.PlayingControl
import ai.flutterclaw.fc_native.PlayingLabels
import ai.flutterclaw.fc_native.PlayingMoved
import ai.flutterclaw.fc_native.PlayingNow
import ai.flutterclaw.fc_native.PlayingPressed
import ai.flutterclaw.fc_native.engine.OpenIntents
import android.app.Notification
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
import android.graphics.Bitmap
import android.media.MediaMetadata
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import org.junit.Test
import org.robolectric.Robolectric.buildService
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowPowerManager

class PlayingTest : PhoneTest() {
    private val labels = PlayingLabels("Sound", "Play", "Pause", "Stop", "Back", "Forward", 15, 30)
    private val now = PlayingNow(
        title = "The news",
        artist = "The radio",
        lengthMillis = 600_000,
        placeMillis = 5_000,
        speed = 1.0,
        isPlaying = true,
        labels = labels,
    )

    private val notices get() = shadowOf(application.getSystemService(NotificationManager::class.java))
    private val notice: Notification? get() = notices.getNotification(PlayingNotice.ID)

    private fun startService(intent: Intent = assertNotNull(shadow.nextStartedService)): PlayingService =
        buildService(PlayingService::class.java, intent).create().startCommand(0, 1).get()

    private val Service.isDone get() = shadowOf(this).isStoppedBySelf

    @Test
    fun `it shows what plays and how to stop it`() {
        native.playing.show(now)
        val notice = assertNotNull(notice)
        assertEquals("The news", notice.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("The radio", notice.extras.getString(Notification.EXTRA_TEXT))
        assertEquals(listOf("Back", "Pause", "Forward", "Stop"), notice.actions.map { it.title })
        assertNotNull(notice.extras.get(Notification.EXTRA_MEDIA_SESSION))
        native.playing.show(now.copy(isPlaying = false, speed = 0.0))
        assertEquals("Play", assertNotNull(this.notice).actions[1].title)
    }

    @Test
    fun `a service of its own keeps it until it is hidden`() {
        native.playing.show(now)
        val service = startService()
        assertEquals(FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK, service.foregroundServiceType)
        assertFalse(native.service.isRunning)
        assertEquals(0, startedEngines)
        // A pause keeps it, so that the user can go on from the lock screen.
        native.playing.show(now.copy(isPlaying = false, speed = 0.0))
        assertFalse(service.isDone)
        native.playing.hide()
        assertTrue(service.isDone)
        assertNull(notice)
        assertNull(shadow.nextStartedService)
    }

    @Test
    fun `a service that comes too late ends at once`() {
        native.playing.show(now)
        native.playing.hide()
        assertTrue(startService().isDone)
        assertNull(notice)
    }

    @Test
    fun `the service begins when the user comes, if Android refused it before`() {
        native.playing.show(now)
        // What happens after a refusal: the service has ended, and the sound goes on.
        assertNotNull(shadow.nextStartedService)
        assertNull(shadow.nextStartedService)
        open()
        assertEquals(PlayingService::class.java.name, shadow.nextStartedService?.component?.className)
    }

    @Test
    fun `what a process left behind goes away with the next one`() {
        native.playing.show(now)
        assertNotNull(notice)
        newProcess()
        assertNotNull(native.playing)
        assertNull(notice)
    }

    @Test
    fun `a pause does not start the service`() {
        native.playing.show(now.copy(isPlaying = false, speed = 0.0))
        assertNull(shadow.nextStartedService)
    }

    @Test
    fun `buttons and keys reach the one who plays`() {
        val events = listen(native.playing.events())
        native.playing.show(now)
        val service = startService()
        service.onStartCommand(PlayingService.intent(application, PlayingControl.PAUSE), 0, 2)
        native.playing.callback.run {
            onPlay()
            onSeekTo(90_000)
            onCustomAction(PlayingControl.FORWARD.name, null)
            onCustomAction("of somebody else", null)
        }
        settle()
        assertEquals(
            listOf(
                PlayingPressed(PlayingControl.PAUSE),
                PlayingPressed(PlayingControl.PLAY),
                PlayingMoved(90_000),
                PlayingPressed(PlayingControl.FORWARD),
            ),
            events.heard,
        )
    }

    @Test
    fun `swiped away it is stopped and does not come back`() {
        val events = listen(native.playing.events())
        native.playing.show(now)
        shadow.nextStartedService
        val swiped = shadowOf(assertNotNull(notice).deleteIntent).savedIntent
        val service = startService(swiped)
        settle()
        assertEquals<List<Any>>(listOf(PlayingPressed(PlayingControl.STOP)), events.heard)
        assertTrue(service.isDone)
        assertNull(shadowOf(service).lastForegroundNotification)
    }

    @Test
    fun `a notification of a process that is gone goes away`() {
        native.playing.show(now)
        newProcess()
        val service = startService(PlayingService.intent(application, PlayingControl.PLAY))
        assertTrue(service.isDone)
        assertNull(notice)
        assertEquals(0, startedEngines)
    }

    @Test
    fun `the system counts on while it plays, and can move it when it knows the length`() {
        val playing = PlayingState.of(now)
        assertEquals(PlaybackState.STATE_PLAYING, playing.state)
        assertEquals(5_000, playing.position)
        assertEquals(1f, playing.playbackSpeed)
        assertTrue(playing.actions and PlaybackState.ACTION_SEEK_TO != 0L)
        assertEquals(listOf("BACK", "FORWARD", "STOP"), playing.customActions.map { it.action })

        val radio = PlayingState.of(now.copy(lengthMillis = null, isPlaying = false, speed = 0.0))
        assertEquals(PlaybackState.STATE_PAUSED, radio.state)
        assertEquals(0L, radio.actions and PlaybackState.ACTION_SEEK_TO)
        assertEquals(listOf("STOP"), radio.customActions.map { it.action })
    }

    @Test
    fun `the picture of the file comes when it is read`() {
        val cover = Bitmap.createBitmap(4, 4, Bitmap.Config.ARGB_8888)
        val asked = mutableListOf<String>()
        val playing = Playing(
            application,
            Handler(Looper.getMainLooper()),
            CoroutineScope(Dispatchers.Main),
            { native.openIntents.pending(OpenIntents.Target.App) },
            worker = Dispatchers.Main,
        ) {
            asked += it
            cover
        }
        playing.show(now.copy(picturePath = "/a.mp3"))
        assertNull(assertNotNull(notice).getLargeIcon())
        settle()
        assertNotNull(assertNotNull(notice).getLargeIcon())
        playing.show(now.copy(picturePath = "/a.mp3", placeMillis = 9_000))
        settle()
        assertEquals(listOf("/a.mp3"), asked)
        assertNotNull(PlayingState.metadata(now, cover).getBitmap(MediaMetadata.METADATA_KEY_ART))
        playing.hide()
        assertNull(notice)
    }

    @Test
    fun `the processor waits for a slow network, and no longer than that`() {
        native.playing.show(now)
        assertFalse(ShadowPowerManager.getLatestWakeLock()?.isHeld ?: false)
        native.playing.show(now.copy(speed = 0.0))
        val lock = assertNotNull(ShadowPowerManager.getLatestWakeLock())
        assertTrue(lock.isHeld)
        native.playing.show(now)
        assertFalse(lock.isHeld)
    }
}
