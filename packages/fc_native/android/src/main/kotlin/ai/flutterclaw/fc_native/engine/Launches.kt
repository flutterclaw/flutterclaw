package ai.flutterclaw.fc_native.engine

import ai.flutterclaw.fc_native.Launched
import ai.flutterclaw.fc_native.NativeLaunch
import ai.flutterclaw.fc_native.NativeLaunchKind
import ai.flutterclaw.fc_native.SystemEvent
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.surfaces.Shortcuts
import android.annotation.SuppressLint
import android.content.Intent
import android.os.BadParcelableException
import android.util.Log
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Everything that opened the app with a purpose, kept until Dart reads it. Main thread only. */
internal class Launches(
    private val events: EventOutbox<SystemEvent>,
    private val openIntents: OpenIntents,
    private val shares: ShareReader,
    private val shortcuts: Shortcuts,
    private val scope: CoroutineScope,
    private val io: CoroutineDispatcher,
) {
    private val waiting = ArrayDeque<NativeLaunch>()

    /**
     * Dart has asked, and does it only once. That is not the same as listening: the stream of the
     * events begins a moment after Dart has opened it, and Dart asks in that moment.
     */
    private var hasAsked = false

    var onNoticeOpened: (id: String, payload: String) -> Unit = { _, _ -> }

    /**
     * The first purpose nobody read yet. If there are more, they follow as events: they came
     * while Dart was still starting.
     */
    fun take(): NativeLaunch? {
        hasAsked = true
        val first = waiting.removeFirstOrNull() ?: return null
        waiting.forEach { events.send(Launched(it)) }
        waiting.clear()
        return first
    }

    fun open(intent: Intent) {
        // Opened again from the list of recent apps, with the intent of the first time.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val target = try {
            openIntents.read(intent)
        } catch (error: BadParcelableException) {
            // Only another app would send such a thing under a name of ours.
            Log.w("Launches", "An intent that cannot be read", error)
            return
        }
        when {
            target is OpenIntents.Target.Place -> openPlace(target)
            target is OpenIntents.Target.Notice -> onNoticeOpened(target.id, target.payload)
            target != null -> Unit
            shares.isShare(intent) -> openShare(intent)
        }
    }

    /** Opens the window without a purpose. */
    fun window(): Intent = openIntents.intent(OpenIntents.Target.App)

    /** From a browser. */
    fun openLink(uri: String) =
        receive(NativeLaunch(NativeLaunchKind.LINK, uri, null, emptyList(), null, null))

    private fun openPlace(place: OpenIntents.Target.Place) {
        // Lets the launcher learn which agent the user talks to.
        place.agentId?.let(shortcuts::reportUsed)
        receive(OpenIntents.launch(place))
    }

    @SuppressLint("InlinedApi") // Before Android 10 nothing sets it.
    private fun openShare(intent: Intent) {
        val agentId = intent.getStringExtra(Intent.EXTRA_SHORTCUT_ID)?.let(shortcuts::agentOf)
        scope.launch {
            withContext(io) { shares.read(intent, agentId) }?.let(::receive)
        }
    }

    /** In the order they came. What Dart has not asked for yet waits, and the later ones behind it. */
    private fun receive(launch: NativeLaunch) {
        if (hasAsked) events.send(Launched(launch)) else waiting.addLast(launch)
    }
}
