package ai.flutterclaw.fc_native.posted

import ai.flutterclaw.fc_native.FcNative
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/** Hears about notifications of other apps while [Posted] keeps it connected. */
internal class PostedListener : NotificationListenerService() {
    private val posted get() = FcNative.of(this).posted

    override fun onListenerConnected() = posted.connected(this)

    override fun onListenerDisconnected() = posted.disconnected(this)

    override fun onNotificationPosted(notification: StatusBarNotification) = posted.arrived(notification)

    override fun onNotificationRemoved(notification: StatusBarNotification) = posted.removed(notification)

    override fun onDestroy() {
        posted.disconnected(this)
        super.onDestroy()
    }
}
