package ai.flutterclaw.fc_native.line

import ai.flutterclaw.fc_native.LineBroken
import ai.flutterclaw.fc_native.LineEvent
import ai.flutterclaw.fc_native.LineHeard
import ai.flutterclaw.fc_native.LineHostApi
import ai.flutterclaw.fc_native.LineQuiet
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.reporting
import android.os.Handler
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * The microphone and the loudspeaker of a live call, or the microphone alone. Nothing is held and no thread runs between two
 * calls. Main thread only.
 */
internal class Line(
    private val main: Handler,
    private val allow: suspend () -> Boolean,
    private val worker: CoroutineDispatcher = Dispatchers.IO,
    private val open: (isCall: Boolean) -> LineSound,
) : LineHostApi {
    private val outbox = EventOutbox<LineEvent>(keepsUnheard = false)
    private var pump: LinePump? = null

    /** Counts up with every start and stop, so that a start which takes long knows that it is void. */
    private var run = 0
    private var isMuted = false

    override fun events() = outbox.events

    override suspend fun start(isCall: Boolean) {
        stop()
        val mine = run
        reporting {
            if (!allow()) throw Failures.permission("The microphone is not allowed")
            val sound = withContext(worker) { open(isCall) }
            if (mine != run) {
                sound.end()
                sound.release()
                throw Failures.failed("The call has ended")
            }
            pump = LinePump(sound, LinePump.Listener(::heard, ::quiet, ::broken)).also {
                it.isMuted = isMuted
                it.start()
            }
        }
    }

    override fun play(pcm: ByteArray) {
        pump?.play(pcm)
    }

    override fun hush() {
        pump?.hush()
    }

    override fun setMuted(isMuted: Boolean) {
        this.isMuted = isMuted
        pump?.isMuted = isMuted
    }

    override fun stop() {
        run++
        isMuted = false
        pump?.close()
        pump = null
    }

    private fun heard(from: LinePump, pcm: ByteArray) = tell(from) { LineHeard(pcm) }

    private fun quiet(from: LinePump) = tell(from) { LineQuiet() }

    private fun broken(from: LinePump, message: String) = tell(from) {
        stop()
        LineBroken(message)
    }

    /** Nothing about a call that is over. */
    private fun tell(from: LinePump, event: () -> LineEvent) {
        main.post { if (from === pump) outbox.send(event()) }
    }
}
