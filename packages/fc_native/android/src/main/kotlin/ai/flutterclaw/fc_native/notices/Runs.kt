package ai.flutterclaw.fc_native.notices

import ai.flutterclaw.fc_native.NoticeTint
import ai.flutterclaw.fc_native.NoticeTopic
import ai.flutterclaw.fc_native.R
import ai.flutterclaw.fc_native.RunPhase
import ai.flutterclaw.fc_native.RunSpec
import ai.flutterclaw.fc_native.engine.OpenIntents
import ai.flutterclaw.fc_native.service.ServiceNotice
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.Handler
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationCompat.ProgressStyle

/**
 * What agents do right now. From Android 16 on the system shows it as a Live Update, in the
 * status bar and on top of the lock screen; before that it is a notification with a bar.
 *
 * While the service runs, its notification shows the first of them. Others have their own.
 */
internal class Runs(
    private val context: Context,
    private val main: Handler,
    private val channels: Channels,
    private val conversations: Conversations,
    private val openIntents: OpenIntents,
    private val service: ServiceNotice,
    private val now: () -> Long = SystemClock::uptimeMillis,
) {
    private class Shown(var spec: RunSpec, var at: Long) {
        var update: Runnable? = null
    }

    private val manager = context.getSystemService(NotificationManager::class.java)
    private val shown = LinkedHashMap<String, Shown>()

    /** The one that the notification of the service shows. */
    private var carried: String? = null

    /** The user swiped them away. */
    private val hidden = LinkedHashSet<String>()

    init {
        service.onShown = { isShown ->
            val before = carried
            carried = null
            val next = if (isShown) shown.values.firstOrNull() else shown[before]
            next?.let { post(it.spec) }
        }
    }

    /** False when nobody can see it. The run itself goes on. */
    fun show(run: RunSpec): Boolean {
        val isVisible = manager.areNotificationsEnabled() && !channels.isOff(NoticeTopic.STATUS)
        if (!isVisible || run.id in hidden) {
            forget(run.id)
            putDown(run.id)
            return false
        }
        val last = shown[run.id]
        when {
            last == null -> {
                shown[run.id] = Shown(run, now())
                post(run)
            }
            last.spec == run -> Unit
            // The user waits for these.
            last.spec.phase != run.phase || now() - last.at >= PAUSE_MILLIS -> {
                last.spec = run
                postNow(last)
            }
            else -> {
                last.spec = run
                if (last.update == null) {
                    val update = Runnable { postNow(last) }
                    last.update = update
                    main.postDelayed(update, PAUSE_MILLIS - (now() - last.at))
                }
            }
        }
        return true
    }

    fun end(run: RunSpec, lingerSeconds: Long) {
        forget(run.id)
        putDown(run.id)
        if (hidden.remove(run.id) || lingerSeconds <= 0) {
            manager.cancel(tag(run.id), Notices.ID)
            return
        }
        if (!manager.areNotificationsEnabled()) return
        manager.notify(tag(run.id), Notices.ID, build(run, lingerSeconds * 1000))
    }

    /** Dart started, so whatever is still shown belongs to a process that died. */
    fun clear() {
        shown.keys.toList().forEach(::forget)
        carried?.let(::putDown)
        manager.activeNotifications.filter { it.tag?.startsWith(TAG) == true }.forEach { manager.cancel(it.tag, it.id) }
    }

    fun hidden(id: String) {
        forget(id)
        if (carried == id) {
            carried = null
            service.hidden()
        }
        hidden += id
        if (hidden.size > MOST_REMEMBERED) hidden.remove(hidden.first())
    }

    private fun forget(id: String) {
        shown.remove(id)?.update?.let(main::removeCallbacks)
    }

    /** The notification of the service is free for another run, or says again what it always says. */
    private fun putDown(id: String) {
        if (carried != id) return
        carried = null
        val next = shown.values.firstOrNull()
        if (next != null) post(next.spec) else service.show(null)
    }

    private fun postNow(run: Shown) {
        run.update?.let(main::removeCallbacks)
        run.update = null
        run.at = now()
        post(run.spec)
    }

    private fun post(run: RunSpec) {
        if (service.isShown && carried == null) {
            carried = run.id
            manager.cancel(tag(run.id), Notices.ID)
        }
        val notification = build(run, null)
        if (carried == run.id) service.show(notification) else manager.notify(tag(run.id), Notices.ID, notification)
    }

    /** [lingerMillis] for a run that is over. */
    private fun build(run: RunSpec, lingerMillis: Long?): Notification {
        val ref = NoticeRef(tag(run.id), run.id, run.payload, isRun = true)
        val isRunning = lingerMillis == null
        val builder = NotificationCompat.Builder(context, channels.ensureStatus())
            .setSmallIcon(R.drawable.fc_notice)
            .setColor(color(run.tint))
            .setContentTitle(run.title)
            .setContentText(run.step)
            .setSubText(run.agent.name)
            .setContentIntent(openIntents.pending(OpenIntents.Target.Notice(run.id, run.payload)))
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            // It says what the user asked for. A lock screen that hides that shows the service.
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(if (carried == run.id) service.forLockScreen() else null)
            .setOngoing(isRunning)
            .setAutoCancel(!isRunning)
            .setWhen(run.startedAtMillis)
            .setRequestPromotedOngoing(isRunning)
        conversations.face(run.agent)?.let { builder.setLargeIcon(it.toIcon(context)) }
        if (lingerMillis == null) {
            builder.setDeleteIntent(Buttons.hidden(context, ref))
        } else {
            builder.setTimeoutAfter(lingerMillis)
        }
        // The system draws the clock itself, so a second costs nothing.
        builder.setShowWhen(run.phase == RunPhase.WORKING).setUsesChronometer(run.phase == RunPhase.WORKING)
        for (button in run.buttons) builder.addAction(Buttons.action(context, ref, button))
        // While it works, the buttons only stop it.
        if (run.phase == RunPhase.NEEDS_YOU) OpenQuestions.mark(builder)
        showProgress(builder, run)
        return builder.build()
    }

    private fun showProgress(builder: NotificationCompat.Builder, run: RunSpec) {
        val total = run.stepsTotal?.toInt()?.takeIf { it in 1..MOST_STEPS }
        val done = (run.stepsDone ?: 0).toInt().coerceIn(0, total ?: 0)
        // Seven characters fit next to the clock in the status bar.
        if (total != null && run.phase == RunPhase.WORKING) builder.setShortCriticalText("$done/$total")
        if (Build.VERSION.SDK_INT < 36) {
            when {
                run.phase == RunPhase.DONE || run.phase == RunPhase.FAILED -> Unit
                total != null -> builder.setProgress(total, done, false)
                run.phase == RunPhase.WORKING -> builder.setProgress(0, 0, true)
            }
            return
        }
        val color = color(run.tint)
        val style = ProgressStyle().setStyledByProgress(true)
        when {
            total != null -> {
                repeat(total) { style.addProgressSegment(ProgressStyle.Segment(1).setColor(color)) }
                style.setProgress(if (run.phase == RunPhase.DONE) total else done)
                // Where the agent waits for the user.
                if (run.phase == RunPhase.NEEDS_YOU && done > 0) {
                    style.addProgressPoint(ProgressStyle.Point(done).setColor(color))
                }
            }
            run.phase == RunPhase.WORKING -> style.setProgressIndeterminate(true)
            else -> style.addProgressSegment(ProgressStyle.Segment(1).setColor(color))
                .setProgress(if (run.phase == RunPhase.DONE) 1 else 0)
        }
        builder.setStyle(style)
    }

    private fun color(tint: NoticeTint): Int {
        val night = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        return (if (night == Configuration.UI_MODE_NIGHT_YES) tint.dark else tint.light).toInt()
    }

    private companion object {
        const val TAG = "run:"
        const val PAUSE_MILLIS = 1_000L

        /** More segments than this cannot be told apart. */
        const val MOST_STEPS = 20
        const val MOST_REMEMBERED = 100

        fun tag(id: String) = TAG + id
    }
}
