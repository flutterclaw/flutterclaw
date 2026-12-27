package ai.flutterclaw.fc_native.surfaces

import ai.flutterclaw.fc_native.NativeLaunchKind
import ai.flutterclaw.fc_native.NativeShortcut
import ai.flutterclaw.fc_native.R
import ai.flutterclaw.fc_native.engine.OpenIntents
import android.content.Context
import android.os.PersistableBundle
import androidx.core.app.Person
import androidx.core.content.LocusIdCompat
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat

/**
 * The menu of the app icon, the agents in the share sheet, and the conversations that
 * notifications belong to. For Android all three are shortcuts.
 *
 * An agent has one shortcut under a fixed id. Notifications of the agent refer to it, which
 * makes them conversations: they get their own section, and the user can set a priority.
 */
internal class Shortcuts(private val context: Context, private val openIntents: OpenIntents) {
    fun set(shortcuts: List<NativeShortcut>) {
        val known = HashSet<String>()
        val most = ShortcutManagerCompat.getMaxShortcutCountPerActivity(context)
        val built = shortcuts.take(most).mapIndexed { rank, shortcut ->
            val icon = Icons.agent(shortcut.orbColors)
            // The first entry of an agent is the one that stands for the agent.
            val agentId = shortcut.agentId?.takeIf(known::add)
            val target = OpenIntents.Target.Place(shortcut.kind, shortcut.agentId, null)
            builder(agentId?.let(::idOf) ?: "item.${shortcut.id}", shortcut.label, target)
                .setRank(rank)
                .setIcon(icon ?: defaultIcon(shortcut.kind))
                .apply { if (agentId != null) asConversation(agentId, shortcut.label, shortcut.orbColors) }
                .build()
        }
        ShortcutManagerCompat.setDynamicShortcuts(context, built)
    }

    /** Makes sure that notifications can refer to the agent and returns the id for it. */
    fun ensureAgent(agentId: String, name: String, orbColors: List<Long>?): String {
        val id = idOf(agentId)
        val existing = find(id)
        val isSame = existing?.shortLabel?.toString() == name &&
            existing.extras?.getLongArray(ORB)?.toList() == orbColors
        if (!isSame) {
            val target = OpenIntents.Target.Place(NativeLaunchKind.CHAT, agentId, null)
            val shortcut = builder(id, name, target)
                .setIcon(Icons.agent(orbColors) ?: defaultIcon(NativeLaunchKind.CHAT))
                .asConversation(agentId, name, orbColors)
                .build()
            ShortcutManagerCompat.pushDynamicShortcut(context, shortcut)
        }
        return id
    }

    fun reportUsed(agentId: String) = ShortcutManagerCompat.reportShortcutUsed(context, idOf(agentId))

    /** The agent that the user chose in the share sheet. */
    fun agentOf(shortcutId: String): String? = find(shortcutId)?.extras?.getString(AGENT)

    private fun find(id: String): ShortcutInfoCompat? = ShortcutManagerCompat.getShortcuts(
        context,
        ShortcutManagerCompat.FLAG_MATCH_DYNAMIC or ShortcutManagerCompat.FLAG_MATCH_CACHED or
            ShortcutManagerCompat.FLAG_MATCH_PINNED,
    ).find { it.id == id }

    private fun builder(id: String, label: String, target: OpenIntents.Target.Place) =
        ShortcutInfoCompat.Builder(context, id)
            .setShortLabel(label.ifBlank { id })
            .setIntent(openIntents.intent(target))

    private fun ShortcutInfoCompat.Builder.asConversation(agentId: String, name: String, orbColors: List<Long>?) =
        setLongLived(true)
            .setLocusId(LocusIdCompat(idOf(agentId)))
            .setPerson(
                Person.Builder().setKey(agentId).setName(name).setBot(true).setIcon(Icons.agent(orbColors)).build(),
            )
            .setCategories(setOf(SHARE_TARGET))
            .setExtras(
                PersistableBundle().apply {
                    putString(AGENT, agentId)
                    // The picture itself cannot be read back.
                    if (orbColors != null) putLongArray(ORB, orbColors.toLongArray())
                },
            )

    private fun defaultIcon(kind: NativeLaunchKind) = IconCompat.createWithResource(
        context,
        when (kind) {
            NativeLaunchKind.TALK -> R.drawable.fc_shortcut_talk
            NativeLaunchKind.INBOX -> R.drawable.fc_shortcut_inbox
            NativeLaunchKind.ROUTINE -> R.drawable.fc_shortcut_routine
            else -> R.drawable.fc_shortcut_ask
        },
    )

    companion object {
        /** Named in `res/xml/fc_shortcuts.xml` as well. */
        const val SHARE_TARGET = "ai.flutterclaw.fc_native.SHARE_WITH_AGENT"
        private const val AGENT = "agent"
        private const val ORB = "orb"

        private fun idOf(agentId: String) = "agent.$agentId"
    }
}
