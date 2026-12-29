package ai.flutterclaw.fc_native.notices

import ai.flutterclaw.fc_native.NoticePermission
import ai.flutterclaw.fc_native.NoticeSpec
import ai.flutterclaw.fc_native.NoticeTopic
import ai.flutterclaw.fc_native.NoticeTopicText
import ai.flutterclaw.fc_native.NoticesHostApi
import ai.flutterclaw.fc_native.ReminderSpec
import ai.flutterclaw.fc_native.RunSpec
import ai.flutterclaw.fc_native.core.Permissions
import ai.flutterclaw.fc_native.core.reporting
import ai.flutterclaw.fc_native.engine.ActivityCalls
import android.Manifest.permission.POST_NOTIFICATIONS
import android.os.Build
import androidx.activity.result.contract.ActivityResultContracts

/** The contract of notifications. */
internal class NoticesApi(
    private val events: NoticeEvents,
    private val channels: Channels,
    private val notices: Notices,
    private val runs: Runs,
    private val reminders: Reminders,
    private val permissions: Permissions,
    private val calls: ActivityCalls,
) : NoticesHostApi {
    override fun events() = events.events

    override fun confirm(receipt: String) = events.confirm(receipt)

    override fun setTopics(texts: List<NoticeTopicText>) = channels.set(texts)

    override suspend fun permission() = when {
        notices.areOn -> NoticePermission.GRANTED
        Build.VERSION.SDK_INT < 33 || permissions.wasAsked(POST_NOTIFICATIONS) -> NoticePermission.DENIED
        // Also on Android 13 and later: the user may have turned them off in the settings.
        permissions.isGranted(POST_NOTIFICATIONS) -> NoticePermission.DENIED
        else -> NoticePermission.NOT_DETERMINED
    }

    override suspend fun requestPermission(): NoticePermission {
        if (notices.areOn || Build.VERSION.SDK_INT < 33) return permission()
        // Null when the user left without an answer, which is not one.
        val answer = calls.start(
            "notifications",
            ActivityResultContracts.RequestPermission(),
            POST_NOTIFICATIONS,
        )
        if (answer != null) permissions.rememberAsked(POST_NOTIFICATIONS)
        return permission()
    }

    override fun isTopicOff(topic: NoticeTopic) = channels.isOff(topic)

    override suspend fun show(notice: NoticeSpec) = reporting { notices.show(notice) }

    override fun dismiss(id: String) = notices.dismiss(id)

    override fun dismissThread(threadId: String) = notices.dismissThread(threadId)

    /** Android counts the notifications itself. */
    override fun setBadge(count: Long) = Unit

    override suspend fun remind(reminder: ReminderSpec) = reporting { reminders.remind(reminder) }

    override suspend fun reminders() = reminders.all

    override suspend fun forgetReminder(id: String) = reminders.forget(id)

    override fun areRemindersExact() = reminders.areExact

    override suspend fun showRun(run: RunSpec) = reporting { runs.show(run) }

    override suspend fun endRun(run: RunSpec, lingerSeconds: Long) = reporting { runs.end(run, lingerSeconds) }

    override suspend fun clearRuns() = runs.clear()
}
