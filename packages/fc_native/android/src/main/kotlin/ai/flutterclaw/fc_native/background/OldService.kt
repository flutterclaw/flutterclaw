package ai.flutterclaw.fc_native.background

import android.content.Context

/** The service of version 1. The plugin that ran it noted in preferences of its own what it was told last. */
internal object OldService {
    private const val PREFIX = "com.pravera.flutter_foreground_task"
    private const val NAME = "$PREFIX.prefs.FOREGROUND_SERVICE_STATUS"
    private const val ACTION = "foregroundServiceAction"
    private const val STOP = "$PREFIX.action.api_stop"

    /** Whether it ran, or would have run again after a restart of the phone. */
    fun wasMeantToRun(context: Context): Boolean {
        val last = context.getSharedPreferences(NAME, Context.MODE_PRIVATE).getString(ACTION, null)
        return last != null && last != STOP
    }
}
