package ai.flutterclaw.fc_native.service

import ai.flutterclaw.fc_native.FcNative
import ai.flutterclaw.fc_native.NativeServiceStop
import android.app.Service
import android.content.Intent
import android.os.IBinder

/**
 * Keeps the process alive while the user wants the agent to be available. Whether it also keeps the
 * phone awake is the choice of [ServiceHold]; otherwise network traffic and alarms wake it.
 *
 * The type is `connectedDevice`, because what it does is keep connections to other devices and
 * servers. Unlike `dataSync` that type has no time limit and may start after a boot.
 */
internal class FcService : Service() {
    private val controller get() = FcNative.of(this).service

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            controller.stopped(this, NativeServiceStop.USER)
            return START_NOT_STICKY
        }
        // Without an intent the system starts it again after it had to end the process.
        return if (controller.started(this, isRestart = intent == null)) START_STICKY else START_NOT_STICKY
    }

    // The window closes and the service goes on: that is what it is for.
    override fun onTaskRemoved(rootIntent: Intent?) = Unit

    /** Android 14 and 15 tell in two ways that a type has used up its time. */
    override fun onTimeout(startId: Int) = controller.stopped(this, NativeServiceStop.SYSTEM)

    override fun onTimeout(startId: Int, fgsType: Int) = controller.stopped(this, NativeServiceStop.SYSTEM)

    override fun onDestroy() {
        controller.destroyed(this)
        super.onDestroy()
    }

    companion object {
        const val ACTION_STOP = "ai.flutterclaw.fc_native.STOP_SERVICE"
    }
}
