package ai.flutterclaw.fc_native.service

import ai.flutterclaw.fc_native.NativeServiceNotice
import ai.flutterclaw.fc_native.R
import ai.flutterclaw.fc_native.core.Settings
import ai.flutterclaw.fc_native.engine.OpenIntents
import ai.flutterclaw.fc_native.notices.Channels
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.content.edit

/**
 * The permanent notification of the service. Its words are stored, because after a boot it must
 * be visible within seconds and Dart needs longer than that. The details are not: an address or a
 * time of the last process would be wrong.
 *
 * While an agent works, it shows the work instead of a second notification that would say so.
 */
internal class ServiceNotice(
    private val context: Context,
    private val settings: Settings,
    private val openIntents: OpenIntents,
    private val channels: Channels,
) {
    var current: NativeServiceNotice = load()
        set(value) {
            if (value == field) return
            field = value
            settings.preferences.edit {
                putString(TITLE, value.title)
                putString(TEXT, value.text)
                putString(STOP, value.stopLabel)
            }
        }

    /** Whether the service runs and shows it. */
    var isShown = false
        set(value) {
            if (value == field) return
            field = value
            if (!value) work = null
            onShown(value)
        }
    var onShown: (Boolean) -> Unit = {}
    private var work: Notification? = null

    /** Null brings the quiet line back. */
    fun show(work: Notification?) {
        this.work = work
        if (isShown) refresh()
    }

    /** The user swiped it away. The next change of the service shows the quiet line. */
    fun hidden() {
        work = null
    }

    fun build(): Notification = work ?: quiet()

    /** What it says while nothing happens. Opened up, it says more to whoever has unlocked the phone. */
    fun quiet(): Notification {
        val builder = base()
        val details = current.details ?: return builder.build()
        return builder
            .setStyle(NotificationCompat.BigTextStyle().bigText(details))
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(base().build())
            .build()
    }

    private fun base(): NotificationCompat.Builder {
        val stop = PendingIntent.getService(
            context,
            0,
            Intent(context, FcService::class.java).setAction(FcService.ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return NotificationCompat.Builder(context, channels.ensureStatus())
            .setSmallIcon(R.drawable.fc_notice)
            .setContentTitle(current.title)
            .setContentText(current.text)
            .setContentIntent(openIntents.pending(OpenIntents.Target.App))
            .addAction(0, current.stopLabel, stop)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
    }

    fun refresh() {
        context.getSystemService(NotificationManager::class.java).notify(ID, build())
    }

    private fun load(): NativeServiceNotice {
        val preferences = settings.preferences
        return NativeServiceNotice(
            preferences.getString(TITLE, null) ?: context.applicationInfo.loadLabel(context.packageManager).toString(),
            preferences.getString(TEXT, null) ?: context.getString(R.string.fc_service_text),
            preferences.getString(STOP, null) ?: context.getString(R.string.fc_service_stop),
            usesMicrophone = false,
        )
    }

    companion object {
        const val ID = 0x5C1A
        private const val TITLE = "service.title"
        private const val TEXT = "service.text"
        private const val STOP = "service.stop"
    }
}
