package ai.flutterclaw.fc_native.notices

import ai.flutterclaw.fc_native.NoticeAgent
import ai.flutterclaw.fc_native.NoticeSpec
import ai.flutterclaw.fc_native.NoticeTopic
import ai.flutterclaw.fc_native.R
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.engine.OpenIntents
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.graphics.Typeface
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.style.StyleSpan
import androidx.core.app.NotificationCompat
import androidx.core.app.Person

/** Shows notices: messages of agents, their questions, and results of routines. */
internal class Notices(
    private val context: Context,
    private val channels: Channels,
    private val conversations: Conversations,
    private val openIntents: OpenIntents,
) {
    private val manager = context.getSystemService(NotificationManager::class.java)

    val areOn get() = manager.areNotificationsEnabled()

    fun show(spec: NoticeSpec) {
        if (!areOn) throw Failures.permission("Notifications are off")
        manager.notify(tag(spec.id), ID, build(spec))
        spec.threadId?.let { showGroup(it, spec) }
    }

    fun dismiss(id: String) {
        val tag = tag(id)
        val group = manager.activeNotifications.find { it.tag == tag }?.notification?.group
        manager.cancel(tag, ID)
        if (group != null) closeGroup(group, without = tag)
    }

    fun dismissThread(threadId: String) {
        val group = group(threadId)
        manager.activeNotifications.filter { it.notification.group == group }.forEach { manager.cancel(it.tag, it.id) }
    }

    private fun build(spec: NoticeSpec): Notification {
        val ref = NoticeRef(tag(spec.id), spec.id, spec.payload, isRun = false)
        val open = openIntents.pending(OpenIntents.Target.Notice(spec.id, spec.payload))
        val builder = base(spec)
            .setContentTitle(spec.title)
            .setContentText(spec.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(spec.body))
            .setContentIntent(open)
            .setAutoCancel(true)
            .setWhen(spec.atMillis)
            .setShowWhen(true)
            .setSilent(spec.isSilent)
            .setCategory(category(spec.topic))
            // The system shows this one while the phone is locked and the user hides the content.
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(base(spec).setContentTitle(spec.hiddenText).build())
        spec.agent?.let { agent ->
            builder.setStyle(message(spec, agent))
            conversations.join(builder, agent)
        }
        spec.expiresInSeconds?.let { builder.setTimeoutAfter(it.coerceAtLeast(1) * 1000) }
        for (button in spec.buttons) builder.addAction(Buttons.action(context, ref, button, open))
        if (spec.buttons.isNotEmpty()) OpenQuestions.mark(builder)
        return builder.build()
    }

    private fun base(spec: NoticeSpec): NotificationCompat.Builder {
        val builder = NotificationCompat.Builder(context, channels.ensure(spec.topic))
            .setSmallIcon(R.drawable.fc_notice)
            .setGroup(spec.threadId?.let(::group))
        spec.agent?.let { builder.setColor(it.color.toInt()) }
        return builder
    }

    /** As in a messenger, where the sender stands above the text. */
    private fun message(spec: NoticeSpec, agent: NoticeAgent): NotificationCompat.MessagingStyle {
        val user = Person.Builder().setName(context.getString(R.string.fc_you)).build()
        val text = SpannableStringBuilder()
        if (spec.title.isNotBlank() && spec.title != agent.name) {
            text.append(spec.title, StyleSpan(Typeface.BOLD), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            if (spec.body.isNotBlank()) text.append("\n")
        }
        text.append(spec.body)
        return NotificationCompat.MessagingStyle(user)
            .addMessage(text, spec.atMillis, conversations.person(agent))
    }

    private fun category(topic: NoticeTopic) = when (topic) {
        NoticeTopic.APPROVALS, NoticeTopic.QUESTIONS, NoticeTopic.REPLIES -> NotificationCompat.CATEGORY_MESSAGE
        NoticeTopic.ROUTINES -> NotificationCompat.CATEGORY_EVENT
        NoticeTopic.STATUS -> NotificationCompat.CATEGORY_STATUS
    }

    /** Notifications of one group are only joined when one of them speaks for all. */
    private fun showGroup(threadId: String, spec: NoticeSpec) {
        val group = group(threadId)
        val tags = members(group).map { it.tag }
        if ((tags + tag(spec.id)).toSet().size < 2) return
        val builder = base(spec)
            .setContentTitle(spec.agent?.name ?: spec.title)
            .setGroupSummary(true)
            // Each of them alerts by itself.
            .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
            .setAutoCancel(true)
            .setContentIntent(openIntents.pending(OpenIntents.Target.Notice(spec.id, spec.payload)))
        spec.agent?.let { conversations.join(builder, it) }
        manager.notify(group, ID, builder.build())
    }

    private fun closeGroup(group: String, without: String) {
        if (members(group).none { it.tag != without }) manager.cancel(group, ID)
    }

    /** All but the one that speaks for the group. */
    private fun members(group: String) =
        manager.activeNotifications.filter { it.notification.group == group && it.tag != group }

    companion object {
        /** The tag tells notices apart. */
        const val ID = 1

        private fun tag(id: String) = "notice:$id"

        private fun group(threadId: String) = "thread:$threadId"
    }
}
