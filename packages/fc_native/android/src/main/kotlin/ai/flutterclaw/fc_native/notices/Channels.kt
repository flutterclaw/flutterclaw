package ai.flutterclaw.fc_native.notices

import ai.flutterclaw.fc_native.NoticeTopic
import ai.flutterclaw.fc_native.NoticeTopicText
import ai.flutterclaw.fc_native.R
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.NotificationManager.IMPORTANCE_DEFAULT
import android.app.NotificationManager.IMPORTANCE_HIGH
import android.app.NotificationManager.IMPORTANCE_LOW
import android.app.NotificationManager.IMPORTANCE_NONE
import android.content.Context

/** One channel per topic, so that the user can silence each on its own. */
internal class Channels(private val context: Context) {
    private val manager = context.getSystemService(NotificationManager::class.java)

    /** Creates the channels or gives existing ones new words, after a change of the language. */
    fun set(texts: List<NoticeTopicText>) {
        manager.createNotificationChannels(texts.map { channel(it.topic, it.name, it.explanation) })
        removeThoseOfVersion1()
    }

    /**
     * Nothing uses them, but the settings of the system would list them for ever. With a channel go
     * its notices, so one that somebody may not have read yet keeps its channel until another start.
     */
    private fun removeThoseOfVersion1() {
        val left = OF_VERSION_1.filter { manager.getNotificationChannel(it) != null }
        if (left.isEmpty()) return
        val shown = manager.activeNotifications.map { it.notification.channelId }
        left.filter { it == SERVICE_OF_VERSION_1 || it !in shown }.forEach(manager::deleteNotificationChannel)
    }

    /** The id of the channel. It gets words of ours if Dart never ran since the installation. */
    fun ensure(topic: NoticeTopic): String {
        val id = id(topic)
        if (manager.getNotificationChannel(id) == null) {
            manager.createNotificationChannel(channel(topic, context.getString(defaultName(topic)), null))
        }
        return id
    }

    fun ensureStatus() = ensure(NoticeTopic.STATUS)

    fun isOff(topic: NoticeTopic) =
        manager.getNotificationChannel(id(topic))?.importance == IMPORTANCE_NONE

    private fun channel(topic: NoticeTopic, name: String, explanation: String?) =
        NotificationChannel(id(topic), name, importance(topic)).apply {
            description = explanation
            if (topic == NoticeTopic.STATUS) setShowBadge(false)
        }

    /** Only the first value counts. After that the user decides. */
    private fun importance(topic: NoticeTopic) = when (topic) {
        NoticeTopic.APPROVALS, NoticeTopic.QUESTIONS, NoticeTopic.REPLIES, NoticeTopic.REMINDERS -> IMPORTANCE_HIGH
        NoticeTopic.ROUTINES, NoticeTopic.PROBLEMS -> IMPORTANCE_DEFAULT
        NoticeTopic.STATUS -> IMPORTANCE_LOW
    }

    private fun defaultName(topic: NoticeTopic) = when (topic) {
        NoticeTopic.APPROVALS -> R.string.fc_topic_approvals
        NoticeTopic.QUESTIONS -> R.string.fc_topic_questions
        NoticeTopic.REPLIES -> R.string.fc_topic_replies
        NoticeTopic.ROUTINES -> R.string.fc_topic_routines
        NoticeTopic.STATUS -> R.string.fc_topic_status
        NoticeTopic.PROBLEMS -> R.string.fc_topic_problems
        NoticeTopic.REMINDERS -> R.string.fc_topic_reminders
    }

    companion object {
        private const val SERVICE_OF_VERSION_1 = "flutterclaw_foreground"
        private val OF_VERSION_1 = listOf(SERVICE_OF_VERSION_1, "flutterclaw_messages", "flutterclaw_reminders")

        fun id(topic: NoticeTopic) = "fc.${topic.name.lowercase()}"
    }
}
