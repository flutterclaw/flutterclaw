package ai.flutterclaw.fc_native.notices

import ai.flutterclaw.fc_native.FcNative
import ai.flutterclaw.fc_native.NoticeButton
import android.app.Activity
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.core.app.RemoteInput

/** The notification a button belongs to. */
internal class NoticeRef(val tag: String, val id: String, val payload: String, val isRun: Boolean) {
    fun writeTo(intent: Intent): Intent = intent
        .putExtra("tag", tag).putExtra("id", id).putExtra("payload", payload).putExtra("run", isRun)

    companion object {
        fun readFrom(intent: Intent) = NoticeRef(
            intent.getStringExtra("tag").orEmpty(),
            intent.getStringExtra("id").orEmpty(),
            intent.getStringExtra("payload").orEmpty(),
            intent.getBooleanExtra("run", false),
        )
    }
}

/** Builds the buttons of notifications and hears about them, also when the app does not run. */
internal object Buttons {
    private const val PRESSED = "ai.flutterclaw.fc_native.PRESSED"
    private const val HIDDEN = "ai.flutterclaw.fc_native.HIDDEN"
    private const val BUTTON = "button"
    private const val REPLY = "reply"
    private const val SERVICE = "service"

    /** [open] is what a tap on the notification does. */
    fun action(
        context: Context,
        ref: NoticeRef,
        button: NoticeButton,
        open: PendingIntent? = null,
    ): NotificationCompat.Action {
        val opening = open.takeIf { button.opensApp }
        val builder = NotificationCompat.Action.Builder(null, button.label, opening ?: pressed(context, ref, button))
            .setAuthenticationRequired(button.needsUnlock)
            .setShowsUserInterface(opening != null)
        button.replyHint?.let { hint ->
            builder.addRemoteInput(RemoteInput.Builder(REPLY).setLabel(hint).build())
                .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
                .setAllowGeneratedReplies(true)
        }
        return builder.build()
    }

    private fun pressed(context: Context, ref: NoticeRef, button: NoticeButton): PendingIntent {
        // Extras do not make two pending intents different, the address does.
        val address = Uri.Builder().scheme("fc-notice").appendPath(ref.tag).appendPath(button.id).build()
        // The system writes the typed text into the intent.
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or when {
            button.replyHint == null -> PendingIntent.FLAG_IMMUTABLE
            Build.VERSION.SDK_INT >= 31 -> PendingIntent.FLAG_MUTABLE
            else -> 0
        }
        // Before Android 12 a button cannot ask for the lock itself, but the system never starts
        // an activity above a locked screen.
        val needsActivity = button.needsUnlock && Build.VERSION.SDK_INT < 31
        val target = if (needsActivity) NoticeButtonActivity::class.java else NoticeReceiver::class.java
        val intent = ref.writeTo(Intent(PRESSED, address, context, target)).putExtra(BUTTON, button.id)
        return if (needsActivity) {
            PendingIntent.getActivity(context, 0, intent, flags)
        } else {
            PendingIntent.getBroadcast(context, 0, intent, flags)
        }
    }

    /** For the notification of the service, see `ServiceNotice.hidden`. */
    fun serviceHidden(context: Context) =
        hidden(context, NoticeRef(SERVICE, SERVICE, payload = "", isRun = false))

    /** For a notification that the user swipes away. */
    fun hidden(context: Context, ref: NoticeRef): PendingIntent {
        val address = Uri.Builder().scheme("fc-notice").appendPath(ref.tag).build()
        return PendingIntent.getBroadcast(
            context,
            0,
            ref.writeTo(Intent(HIDDEN, address, context, NoticeReceiver::class.java)),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    fun receive(context: Context, intent: Intent, pending: BroadcastReceiver.PendingResult?) {
        val native = FcNative.of(context)
        val ref = NoticeRef.readFrom(intent)
        if (intent.action == HIDDEN) {
            if (ref.isRun) {
                native.runs.hidden(ref.id)
                // Not worth starting Dart for: it hears of it when it runs the next time.
                native.noticeEvents.hidden(ref.id)
            } else {
                native.service.hidden()
            }
            pending?.finish()
            return
        }
        val text = RemoteInput.getResultsFromIntent(intent)?.getCharSequence(REPLY)?.toString()
        native.noticeEvents.pressed(ref.id, intent.getStringExtra(BUTTON).orEmpty(), text, ref.payload)
        if (!ref.isRun) answered(context, ref, text)
        native.runDart(pending)
    }

    /**
     * Shows at once that the answer arrived, long before Dart can. Without its buttons nobody
     * can answer a notice a second time.
     */
    private fun answered(context: Context, ref: NoticeRef, text: String?) {
        if (text == null) {
            FcNative.of(context).notices.cancel(ref.tag)
            return
        }
        val manager = context.getSystemService(NotificationManager::class.java)
        // Until the notification is posted again, Android turns a wheel in its text field.
        val shown = manager.activeNotifications.find { it.tag == ref.tag } ?: return
        // The builder cannot take the buttons away: it keeps the old ones when it has none.
        val notification = shown.notification.apply { actions = null }
        val updated = Notification.Builder.recoverBuilder(context, notification)
            .setRemoteInputHistory(arrayOf(text))
            .setOnlyAlertOnce(true)
            .build()
        manager.notify(ref.tag, Notices.ID, updated)
    }
}

internal class NoticeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Buttons.receive(context, intent, goAsync())
}

/** Never visible. See [Buttons]. */
internal class NoticeButtonActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Buttons.receive(this, intent, null)
        finish()
    }
}
