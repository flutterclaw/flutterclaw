package ai.flutterclaw.fc_native.playing

import ai.flutterclaw.fc_native.PlayingControl
import ai.flutterclaw.fc_native.PlayingEvent
import ai.flutterclaw.fc_native.PlayingHostApi
import ai.flutterclaw.fc_native.PlayingMoved
import ai.flutterclaw.fc_native.PlayingNow
import ai.flutterclaw.fc_native.PlayingPressed
import ai.flutterclaw.fc_native.core.EventOutbox
import android.annotation.SuppressLint
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
import android.graphics.Bitmap
import android.media.session.MediaSession
import android.os.Bundle
import android.os.Handler
import android.os.PowerManager
import android.util.Log
import androidx.core.app.ServiceCompat
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * What the app plays, as the system shows it: on the lock screen and in the quick settings, and to
 * headphones, watches and cars. There is a session only between [show] and [hide], so that the keys
 * of headphones go to the player of the user at all other times.
 *
 * While it is shown [PlayingService] keeps the process, or Android would stop the sound soon after the
 * user has left the app. The permanent service of the agents has nothing to do with it. Main thread
 * only.
 */
internal class Playing(
    private val context: Context,
    private val main: Handler,
    private val scope: CoroutineScope,
    openApp: () -> PendingIntent,
    private val worker: CoroutineDispatcher = Dispatchers.IO,
    private val readPicture: (String) -> Bitmap? = SoundPicture::read,
) : PlayingHostApi {
    private val outbox = EventOutbox<PlayingEvent>(keepsUnheard = false)
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val notice = PlayingNotice(context, openApp)
    private val network by lazy {
        context.getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "FlutterClaw:playing")
            .apply { setReferenceCounted(false) }
    }

    private var now: PlayingNow? = null
    private var session: MediaSession? = null
    private var service: Service? = null
    private var picture: Bitmap? = null
    private var reading: Job? = null

    init {
        // One that no service held outlives the process that played.
        manager.cancel(PlayingNotice.ID)
    }

    override fun events() = outbox.events

    /** Android did not allow the service when the sound began in the background. Now it does. */
    fun userIsBack() {
        if (service == null && now?.isPlaying == true) askForService()
    }

    override fun show(now: PlayingNow) {
        val before = this.now
        this.now = now
        if (now.picturePath != before?.picturePath) read(now.picturePath)
        val session = session ?: open().also { session = it }
        session.setMetadata(PlayingState.metadata(now, picture))
        session.setPlaybackState(PlayingState.of(now))
        manager.notify(PlayingNotice.ID, notice.build(now, session.sessionToken, picture))
        if (service == null && now.isPlaying) askForService()
        waitForNetwork(now.isPlaying && now.speed == 0.0)
    }

    override fun hide() {
        now = null
        reading?.cancel()
        picture = null
        waitForNetwork(false)
        session?.run {
            isActive = false
            release()
        }
        session = null
        service?.let {
            service = null
            ServiceCompat.stopForeground(it, ServiceCompat.STOP_FOREGROUND_REMOVE)
            it.stopSelf()
        }
        manager.cancel(PlayingNotice.ID)
    }

    /** Called by the service, with what was pressed in the notification or null. */
    fun started(running: Service, control: PlayingControl?) {
        control?.let(::press)
        val now = now
        val session = session
        if (now == null || session == null) {
            // It was stopped meanwhile, or the notification is one of a process that is gone.
            manager.cancel(PlayingNotice.ID)
            running.stopSelf()
            return
        }
        if (service === running) return
        // One that was swiped away must not come back for the moment until Dart has heard of it.
        if (control == PlayingControl.STOP || !goToForeground(running, now, session)) {
            running.stopSelf()
        } else {
            service = running
        }
    }

    fun destroyed(running: Service) {
        if (service === running) service = null
    }

    private fun press(control: PlayingControl) = outbox.send(PlayingPressed(control))

    /**
     * Not `startForegroundService`: that ends the app when the sound is stopped before the service
     * has begun. Without the service the sound goes on for as long as something else keeps the app,
     * such as its window or the service of the agents.
     */
    private fun askForService() {
        try {
            context.startService(Intent(context, PlayingService::class.java))
        } catch (error: IllegalStateException) {
            Log.i(TAG, "Not from the background: ${error.message}")
        } catch (error: SecurityException) {
            Log.w(TAG, "No service", error)
        }
    }

    @SuppressLint("InlinedApi") // ServiceCompat leaves the type out before Android 10.
    private fun goToForeground(running: Service, now: PlayingNow, session: MediaSession) = try {
        ServiceCompat.startForeground(
            running,
            PlayingNotice.ID,
            notice.build(now, session.sessionToken, picture),
            FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
        )
        true
    } catch (error: IllegalStateException) {
        Log.i(TAG, "Not from the background: ${error.message}")
        false
    } catch (error: SecurityException) {
        Log.w(TAG, "No service", error)
        false
    }

    private fun open() = MediaSession(context, "FlutterClaw").apply {
        setCallback(callback, main)
        setSessionActivity(notice.openApp())
        isActive = true
    }

    private fun read(path: String?) {
        reading?.cancel()
        picture = null
        if (path == null) return
        reading = scope.launch {
            picture = withContext(worker) { readPicture(path) } ?: return@launch
            now?.let(::show)
        }
    }

    /**
     * Sound that is heard keeps the processor awake by itself. While the network is slow nothing is
     * heard, and with a sleeping processor the rest would never come.
     */
    private fun waitForNetwork(isWaiting: Boolean) {
        if (isWaiting) network.acquire(PATIENCE_MILLIS) else if (network.isHeld) network.release()
    }

    /** What headphones, a watch, the lock screen and the quick settings ask for. */
    val callback = object : MediaSession.Callback() {
        override fun onPlay() = press(PlayingControl.PLAY)

        override fun onPause() = press(PlayingControl.PAUSE)

        override fun onStop() = press(PlayingControl.STOP)

        override fun onRewind() = press(PlayingControl.BACK)

        override fun onFastForward() = press(PlayingControl.FORWARD)

        override fun onSeekTo(pos: Long) = outbox.send(PlayingMoved(pos))

        override fun onCustomAction(action: String, extras: Bundle?) {
            PlayingControl.entries.firstOrNull { it.name == action }?.let(::press)
        }
    }

    private companion object {
        const val TAG = "Playing"
        const val PATIENCE_MILLIS = 60_000L
    }
}
