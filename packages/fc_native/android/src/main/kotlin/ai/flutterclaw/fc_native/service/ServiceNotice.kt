package ai.flutterclaw.fc_native.service

import ai.flutterclaw.fc_native.NativeLaunchKind
import ai.flutterclaw.fc_native.NativeServiceNotice
import ai.flutterclaw.fc_native.R
import ai.flutterclaw.fc_native.engine.OpenIntents
import ai.flutterclaw.fc_native.notices.Buttons
import ai.flutterclaw.fc_native.notices.Channels
import ai.flutterclaw.fc_native.surfaces.Orb
import ai.flutterclaw.fc_native.surfaces.now
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import androidx.core.app.NotificationCompat

/**
 * The permanent notification of the service: the agent, what comes next, and the ways to reach it.
 * Android insists on it, and the user has to live with it, so it is silent, says nothing about
 * servers and changes only when its words do.
 *
 * It uses the template of the system, which every maker has fitted to its own notifications. Its
 * channel is that of the running work, with the lowest importance that Android accepts for a
 * service. A channel of its own would come back on phones where the user has turned this one off.
 *
 * While an agent works, it shows the work instead of a second notification that would say so.
 */
internal class ServiceNotice(
    private val context: Context,
    private val openIntents: OpenIntents,
    private val channels: Channels,
    private val kept: KeptNotice,
) {
    private var lasting = kept.read()

    var current: NativeServiceNotice = lasting
        set(value) {
            if (value == field) return
            field = value
            if (!value.isLasting) return
            lasting = value
            kept.write(value)
        }

    /** Whether it is there: the service runs, and the user has not swiped it away. */
    var isShown = false
        set(value) {
            if (value == field) return
            field = value
            if (!value) work = null
            onShown(value)
        }
    var onShown: (Boolean) -> Unit = {}
    private var work: Notification? = null
    private var orb: Pair<List<Long>, Bitmap>? = null

    /** Null brings the quiet line back. */
    fun show(work: Notification?) {
        this.work = work
        refresh()
    }

    /**
     * The user swiped it away, which Android allows from version 13 on. The service goes on, and
     * nothing it has to say is worth coming back for: that waits until it starts anew or needs
     * the microphone. What agents work on has notifications of its own until then.
     */
    fun hidden() {
        isShown = false
    }

    fun build(): Notification = work ?: quiet()

    /** What it says while nothing happens. */
    private fun quiet(): Notification {
        val words = current
        val builder = base(words.text)
            // Opened up, a long name of a routine has all the lines it needs.
            .setStyle(NotificationCompat.BigTextStyle().bigText(words.text))
            .setDeleteIntent(Buttons.serviceHidden(context))
        words.askLabel?.let { open(builder, R.drawable.fc_icon_ask, it, NativeLaunchKind.ASK) }
        words.talkLabel?.let { open(builder, R.drawable.fc_icon_talk, it, NativeLaunchKind.TALK) }
        words.stopLabel?.let { builder.addAction(0, it, stop()) }
        if (words.publicText != null) {
            builder.setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setPublicVersion(forLockScreen())
        }
        return builder.build()
    }

    /** For everybody who picks up the phone. */
    fun forLockScreen(): Notification = base(current.publicText ?: current.text).build()

    private fun base(text: String): NotificationCompat.Builder {
        val words = current
        val builder = NotificationCompat.Builder(context, channels.ensureStatus())
            .setSmallIcon(R.drawable.fc_notice)
            .setContentTitle(words.title)
            .setContentText(text)
            .setContentIntent(openIntents.pending(OpenIntents.Target.App))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            // Work that is over within ten seconds then shows nothing at all. An open microphone
            // is seen at once.
            .setForegroundServiceBehavior(
                if (words.usesMicrophone) {
                    NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE
                } else {
                    NotificationCompat.FOREGROUND_SERVICE_DEFERRED
                },
            )
        // Agents that are gone keep their face, also when Dart has not met them yet. Work and a
        // conversation have a button to end them, and may be about another agent.
        val look = if (words.orbColors.isEmpty() && words.stopLabel == null) lasting else words
        look.tint?.let { builder.setColor(it.now(context)) }
        return builder.setLargeIcon(orbOf(look.orbColors))
    }

    /** The sphere alone, without the square that launchers want around it. */
    private fun orbOf(colors: List<Long>): Bitmap? {
        if (colors.size != 3) return null
        orb?.let { (of, picture) -> if (of == colors) return picture }
        val size = context.resources.getDimensionPixelSize(android.R.dimen.notification_large_icon_width)
        return Orb.draw(size, colors.map { it.toInt() }, ring = null).also { orb = colors to it }
    }

    private fun open(builder: NotificationCompat.Builder, icon: Int, label: String, kind: NativeLaunchKind) {
        val target = OpenIntents.Target.Place(kind, current.agentId, null)
        builder.addAction(
            NotificationCompat.Action.Builder(icon, label, openIntents.pending(target))
                .setShowsUserInterface(true)
                .build(),
        )
    }

    private fun stop() = PendingIntent.getService(
        context,
        0,
        Intent(context, FcService::class.java).setAction(FcService.ACTION_STOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    fun refresh() {
        if (isShown) context.getSystemService(NotificationManager::class.java).notify(ID, build())
    }

    companion object {
        const val ID = 0x5C1A
    }
}
