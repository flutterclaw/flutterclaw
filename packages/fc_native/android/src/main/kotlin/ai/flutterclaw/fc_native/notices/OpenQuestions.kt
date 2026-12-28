package ai.flutterclaw.fc_native.notices

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.os.Bundle
import androidx.core.app.NotificationCompat

/**
 * Notifications of this app that wait for an answer. An agent that operates the screen must not
 * reach them, or it could allow itself what it asked for and speak in the name of the user.
 */
object OpenQuestions {
    private const val ASKS = "ai.flutterclaw.fc_native.asks"

    internal fun mark(builder: NotificationCompat.Builder) {
        builder.addExtras(Bundle().apply { putBoolean(ASKS, true) })
    }

    /** Also right after a restart of the process, because the system keeps the notifications. */
    fun areShown(context: Context): Boolean =
        context.getSystemService(NotificationManager::class.java).activeNotifications.any {
            isOne(it.notification)
        }

    /** An answered notice stays for a while without its buttons. */
    internal fun isOne(notification: Notification) =
        notification.extras.getBoolean(ASKS) && !notification.actions.isNullOrEmpty()
}
