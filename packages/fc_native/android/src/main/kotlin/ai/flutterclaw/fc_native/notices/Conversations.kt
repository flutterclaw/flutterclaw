package ai.flutterclaw.fc_native.notices

import ai.flutterclaw.fc_native.NoticeAgent
import ai.flutterclaw.fc_native.surfaces.Icons
import ai.flutterclaw.fc_native.surfaces.Shortcuts
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.content.LocusIdCompat
import androidx.core.graphics.drawable.IconCompat

/** Presents agents to Android as people the user has conversations with. */
internal class Conversations(private val shortcuts: Shortcuts) {
    /** Null for an agent whose look is not known. */
    fun face(agent: NoticeAgent): IconCompat? = Icons.agent(agent.orbColors)

    fun person(agent: NoticeAgent): Person = Person.Builder()
        .setKey(agent.id)
        .setName(agent.name)
        .setBot(true)
        .setIcon(face(agent))
        .build()

    /** Puts [notification] into the section for conversations. */
    fun join(notification: NotificationCompat.Builder, agent: NoticeAgent) {
        val id = shortcuts.ensureAgent(agent.id, agent.name, agent.orbColors)
        notification.setShortcutId(id).setLocusId(LocusIdCompat(id))
    }
}
