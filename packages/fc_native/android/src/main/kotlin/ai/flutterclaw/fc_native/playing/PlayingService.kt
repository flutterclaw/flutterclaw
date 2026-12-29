package ai.flutterclaw.fc_native.playing

import ai.flutterclaw.fc_native.FcNative
import ai.flutterclaw.fc_native.PlayingControl
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.IBinder

/**
 * Keeps the process while something is played, and hears the buttons of the notification. It starts
 * no Dart: whatever plays was started by Dart that runs.
 */
internal class PlayingService : Service() {
    private val playing get() = FcNative.of(this).playing

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        playing.started(this, PlayingControl.entries.firstOrNull { it.name == intent?.action })
        // What was played is gone with the process.
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        playing.destroyed(this)
        super.onDestroy()
    }

    companion object {
        fun intent(context: Context, control: PlayingControl): Intent =
            Intent(context, PlayingService::class.java).setAction(control.name)
    }
}
