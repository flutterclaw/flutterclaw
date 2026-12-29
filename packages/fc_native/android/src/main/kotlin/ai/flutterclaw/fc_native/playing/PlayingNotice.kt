package ai.flutterclaw.fc_native.playing

import ai.flutterclaw.fc_native.PlayingControl
import ai.flutterclaw.fc_native.PlayingNow
import ai.flutterclaw.fc_native.R
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.graphics.Bitmap
import android.graphics.drawable.Icon
import android.media.session.MediaSession

/** The notification that the system turns into its player. */
internal class PlayingNotice(private val context: Context, val openApp: () -> PendingIntent) {
    private val manager = context.getSystemService(NotificationManager::class.java)

    fun build(now: PlayingNow, token: MediaSession.Token, picture: Bitmap?): Notification {
        val labels = now.labels
        // A channel that is there only takes the new name, after a change of the language.
        val channel = NotificationChannel(CHANNEL, labels.topic, NotificationManager.IMPORTANCE_LOW)
        channel.setShowBadge(false)
        manager.createNotificationChannel(channel)

        val main = if (now.isPlaying) {
            button(PlayingControl.PAUSE, labels.pause, R.drawable.fc_sound_pause)
        } else {
            button(PlayingControl.PLAY, labels.play, R.drawable.fc_sound_play)
        }
        val extras = PlayingState.extras(now).associate { it.control to button(it.control, it.label, it.icon) }
        val buttons = listOfNotNull(
            extras[PlayingControl.BACK],
            main,
            extras[PlayingControl.FORWARD],
            extras[PlayingControl.STOP],
        )
        val style = Notification.MediaStyle()
            .setMediaSession(token)
            .setShowActionsInCompactView(*IntArray(minOf(buttons.size, 3)) { it })
        return Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.fc_notice)
            .setContentTitle(now.title)
            .setContentText(now.artist)
            .setLargeIcon(picture)
            .setContentIntent(openApp())
            .setDeleteIntent(press(PlayingControl.STOP))
            .setStyle(style)
            .setOngoing(now.isPlaying)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_TRANSPORT)
            // Dart has left out what a locked phone must not show.
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .apply { buttons.forEach(::addAction) }
            .build()
    }

    private fun button(control: PlayingControl, label: String, icon: Int) =
        Notification.Action.Builder(Icon.createWithResource(context, icon), label, press(control)).build()

    private fun press(control: PlayingControl): PendingIntent = PendingIntent.getService(
        context,
        0,
        PlayingService.intent(context, control),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    companion object {
        const val ID = 0x5C1B
        const val CHANNEL = "fc.playing"
    }
}
