package ai.flutterclaw.fc_native.engine

import ai.flutterclaw.fc_native.NativeLaunch
import ai.flutterclaw.fc_native.NativeLaunchKind
import ai.flutterclaw.fc_native.core.Settings
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri

/**
 * The intents with which our own notifications, shortcuts, tile and widget open the app.
 *
 * They carry a key that only we know. Without it an intent of another app could make the app
 * listen to the microphone or show a chat of its choice.
 */
internal class OpenIntents(private val context: Context, private val settings: Settings) {
    /** What the user tapped. */
    sealed interface Target {
        /** Just the app. */
        data object App : Target

        data class Place(val kind: NativeLaunchKind, val agentId: String?, val targetId: String?) : Target

        data class Notice(val id: String, val payload: String) : Target
    }

    fun intent(target: Target): Intent {
        val component = context.packageManager.getLaunchIntentForPackage(context.packageName)?.component
        val intent = Intent(ACTION)
            .setComponent(component)
            .setPackage(context.packageName)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            .putExtra(KEY, settings.linkKey)
        when (target) {
            Target.App -> Unit
            is Target.Place -> intent
                .putExtra(KIND, target.kind.name)
                .putExtra(AGENT, target.agentId)
                .putExtra(TARGET, target.targetId)
            is Target.Notice -> intent.putExtra(NOTICE, target.id).putExtra(PAYLOAD, target.payload)
        }
        // Extras do not make two pending intents different, the address does.
        return intent.setData(address(target))
    }

    fun pending(target: Target): PendingIntent = PendingIntent.getActivity(
        context,
        0,
        intent(target),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    /** Null when [intent] does not come from us. */
    fun read(intent: Intent): Target? {
        if (intent.action != ACTION || intent.getStringExtra(KEY) != settings.linkKey) return null
        intent.getStringExtra(NOTICE)?.let { id ->
            return Target.Notice(id, intent.getStringExtra(PAYLOAD).orEmpty())
        }
        val kind = NativeLaunchKind.entries.find { it.name == intent.getStringExtra(KIND) }
            ?: return Target.App
        return Target.Place(kind, intent.getStringExtra(AGENT), intent.getStringExtra(TARGET))
    }

    private fun address(target: Target): Uri {
        val parts = when (target) {
            Target.App -> listOf("app")
            is Target.Place -> listOf("place", target.kind.name, target.agentId, target.targetId)
            is Target.Notice -> listOf("notice", target.id)
        }
        return parts.fold(Uri.Builder().scheme("fc-open")) { uri, part -> uri.appendPath(part.orEmpty()) }.build()
    }

    companion object {
        fun launch(place: Target.Place) =
            NativeLaunch(place.kind, null, null, emptyList(), place.agentId, place.targetId)

        private const val ACTION = "ai.flutterclaw.fc_native.OPEN"
        private const val KEY = "key"
        private const val KIND = "kind"
        private const val AGENT = "agent"
        private const val TARGET = "target"
        private const val NOTICE = "notice"
        private const val PAYLOAD = "payload"
    }
}
