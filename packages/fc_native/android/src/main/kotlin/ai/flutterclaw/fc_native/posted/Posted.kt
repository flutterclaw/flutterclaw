package ai.flutterclaw.fc_native.posted

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.PostedAccess
import ai.flutterclaw.fc_native.PostedAccessChanged
import ai.flutterclaw.fc_native.PostedArrived
import ai.flutterclaw.fc_native.PostedEvent
import ai.flutterclaw.fc_native.PostedHostApi
import ai.flutterclaw.fc_native.PostedNotice
import ai.flutterclaw.fc_native.PostedRemoved
import ai.flutterclaw.fc_native.core.AccessSwitch
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.RestrictedSettings
import ai.flutterclaw.fc_native.core.reporting
import ai.flutterclaw.fc_native.core.unpacked
import android.app.ActivityOptions
import android.app.Notification
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.BadParcelableException
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Notifications of other apps, for agents the user lets read them.
 *
 * The system wakes a connected listener for every notification of every app. It is therefore
 * connected only while somebody listens or asks. Main thread only.
 */
internal class Posted(
    private val context: Context,
    private val main: Handler,
    private val mayOpenApps: () -> Boolean,
) : PostedHostApi {
    private val outbox: EventOutbox<PostedEvent> = EventOutbox(keepsUnheard = false, onListening = ::listening)
    private val component = ComponentName(context, PostedListener::class.java)
    private val switch = AccessSwitch(context, component)
    private var connected: PostedListener? = null
    private var connecting: CompletableDeferred<PostedListener>? = null

    override fun events() = outbox.events

    /** Only some editions of the app declare the service. */
    private val isIncluded by lazy {
        try {
            context.packageManager.getServiceInfo(component, PackageManager.MATCH_DISABLED_COMPONENTS)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
    }

    override fun access(): PostedAccess {
        if (!isIncluded) return PostedAccess.UNSUPPORTED
        val allowed = Settings.Secure.getString(context.contentResolver, ALLOWED_LISTENERS).orEmpty()
        if (allowed.split(':').any { ComponentName.unflattenFromString(it) == component }) {
            RestrictedSettings.rememberOpened(context)
            return PostedAccess.ON
        }
        return if (RestrictedSettings.areLocked(context)) PostedAccess.RESTRICTED else PostedAccess.OFF
    }

    override fun openAccessSettings() {
        if (!isIncluded) throw Failures.unsupported("This edition cannot read notifications of other apps")
        val list = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
        val details = if (Build.VERSION.SDK_INT < 30) list else {
            Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS).putExtra(
                Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,
                component.flattenToString(),
            )
        }
        for (intent in listOf(switch.next(details), list)) {
            try {
                context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return
            } catch (_: ActivityNotFoundException) {
                continue
            }
        }
        throw Failures.unsupported("The settings of this phone have no such page")
    }

    override suspend fun list(): List<PostedNotice> = reporting {
        val all = listener().activeNotifications.orEmpty().filter { it.packageName != context.packageName }
        val groups = all.filterNot { it.isSummary }.mapTo(HashSet()) { it.groupKey }
        all.filterNot { it.isSummary && it.groupKey in groups }
            .sortedByDescending { it.postTime }
            .map(::read)
    }

    override suspend fun open(key: String) {
        val target = find(key).notification.contentIntent
            ?: throw Failures.unsupported("The notification opens nothing")
        // Android would drop it without a word.
        if (Build.VERSION.SDK_INT >= 29 && target.showsPage && !mayOpenApps()) {
            throw Failures.background("Only a visible app may open another one")
        }
        send(target)
    }

    override suspend fun dismiss(key: String) {
        val notification = find(key)
        if (!notification.isClearable) throw Failures.unsupported("The app does not let it be removed")
        reporting { listener().cancelNotification(notification.key) }
    }

    override suspend fun reply(key: String, text: String) {
        val action = find(key).notification.replyAction()
            ?: throw Failures.unsupported("The notification takes no reply")
        val results = Bundle()
        val inputs = action.remoteInputs
        inputs.filter { it.allowFreeFormInput }.forEach { results.putCharSequence(it.resultKey, text) }
        val intent = Intent()
        RemoteInput.addResultsToIntent(inputs, intent, results)
        if (Build.VERSION.SDK_INT >= 28) RemoteInput.setResultsSource(intent, RemoteInput.SOURCE_FREE_FORM_INPUT)
        send(action.actionIntent, intent)
    }

    /** Before Android 12 nobody can tell, and hardly any notification does something else. */
    private val PendingIntent.showsPage get() = Build.VERSION.SDK_INT < 31 || isActivity

    private fun send(target: PendingIntent, extras: Intent? = null) = try {
        val options = if (Build.VERSION.SDK_INT < 34) null else {
            // The app behind the notification is opened in our name.
            @Suppress("DEPRECATION")
            ActivityOptions.makeBasic()
                .setPendingIntentBackgroundActivityStartMode(ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED)
                .toBundle()
        }
        target.send(context, 0, extras, null, null, null, options)
    } catch (_: PendingIntent.CanceledException) {
        throw Failures.notFound("The notification is gone")
    }

    private suspend fun find(key: String): StatusBarNotification =
        reporting { listener().getActiveNotifications(arrayOf(key)).orEmpty().firstOrNull() }
            ?.takeIf { it.packageName != context.packageName }
            ?: throw Failures.notFound("The notification is gone")

    /** The connected listener. Connecting takes the system some milliseconds. */
    private suspend fun listener(): PostedListener {
        connected?.let { return it }
        if (access() != PostedAccess.ON) throw NativeError("off", "The access to notifications is off")
        val waiting = connecting ?: CompletableDeferred<PostedListener>().also { connecting = it }
        connect()
        return withTimeoutOrNull(CONNECT_MILLIS) { waiting.await() }
            // The access itself still says that it is on, so both can be told apart.
            ?: throw NativeError("off", "The system does not connect the listener")
    }

    private fun listening(isListening: Boolean) {
        main.removeCallbacks(disconnect)
        if (isListening) {
            if (access() == PostedAccess.ON) connect()
        } else {
            main.postDelayed(disconnect, LINGER_MILLIS)
        }
    }

    private val disconnect = Runnable {
        if (!outbox.isListening) connected?.requestUnbind()
    }

    private fun connect() {
        main.removeCallbacks(disconnect)
        enable()
        if (connected == null) reporting { NotificationListenerService.requestRebind(component) }
        if (!outbox.isListening) main.postDelayed(disconnect, LINGER_MILLIS)
    }

    private fun enable() = context.packageManager.setComponentEnabledSetting(
        component,
        PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
        PackageManager.DONT_KILL_APP,
    )

    // Called by the service.

    fun connected(listener: PostedListener) {
        connected = listener
        connecting?.complete(listener)
        connecting = null
        outbox.send(PostedAccessChanged(PostedAccess.ON))
        // The system connects it by itself as soon as the user allows it.
        if (!outbox.isListening) main.postDelayed(disconnect, LINGER_MILLIS)
    }

    fun disconnected(listener: PostedListener) {
        if (connected !== listener) return
        connected = null
        val access = access()
        if (access != PostedAccess.ON) outbox.send(PostedAccessChanged(access))
    }

    fun arrived(notification: StatusBarNotification) {
        if (!outbox.isListening || notification.packageName == context.packageName) return
        // The ones it speaks for arrive by themselves.
        if (!notification.isSummary) outbox.send(PostedArrived(read(notification)))
    }

    fun removed(notification: StatusBarNotification) {
        if (!outbox.isListening || notification.packageName == context.packageName) return
        outbox.send(PostedRemoved(notification.key, notification.packageName))
    }

    private fun read(posted: StatusBarNotification): PostedNotice {
        val notification = posted.notification
        val extras = notification.extras.unpacked()
        fun text(key: String) = value { extras.getCharSequence(key) }?.toString()?.takeIf { it.isNotBlank() }
        return PostedNotice(
            key = posted.key,
            packageName = posted.packageName,
            appName = appName(posted.packageName),
            title = text(Notification.EXTRA_CONVERSATION_TITLE) ?: text(Notification.EXTRA_TITLE),
            text = text(Notification.EXTRA_BIG_TEXT) ?: text(Notification.EXTRA_TEXT)
                ?: value { extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES) }?.joinToString("\n"),
            subText = text(Notification.EXTRA_SUB_TEXT),
            category = notification.category,
            channelId = notification.channelId,
            postedMillis = posted.postTime,
            isOngoing = posted.isOngoing,
            canDismiss = posted.isClearable,
            canReply = notification.replyAction() != null,
        )
    }

    /** The other app can put anything under any name. */
    private fun <T> value(read: () -> T?): T? = try {
        read()
    } catch (_: BadParcelableException) {
        null
    }

    private fun appName(packageName: String): String = try {
        val packages = context.packageManager
        packages.getApplicationLabel(packages.getApplicationInfo(packageName, 0)).toString()
    } catch (_: PackageManager.NameNotFoundException) {
        // Only apps that `<queries>` names, or that talk to us, can be seen.
        packageName
    }

    private val StatusBarNotification.isSummary
        get() = notification.flags and Notification.FLAG_GROUP_SUMMARY != 0

    private fun Notification.replyAction() =
        actions.orEmpty().firstOrNull { action -> action.remoteInputs.orEmpty().any { it.allowFreeFormInput } }

    private companion object {
        /** `Settings.Secure.ENABLED_NOTIFICATION_LISTENERS`, which is not public. */
        const val ALLOWED_LISTENERS = "enabled_notification_listeners"
        const val CONNECT_MILLIS = 5_000L

        /** Several questions in a row should not connect it again each time. */
        const val LINGER_MILLIS = 30_000L
    }
}
