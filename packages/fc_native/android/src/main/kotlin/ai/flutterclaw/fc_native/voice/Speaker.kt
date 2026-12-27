package ai.flutterclaw.fc_native.voice

import ai.flutterclaw.fc_native.NativeSentence
import ai.flutterclaw.fc_native.NativeVoice
import ai.flutterclaw.fc_native.VoiceEnded
import ai.flutterclaw.fc_native.VoiceEvent
import ai.flutterclaw.fc_native.VoiceFailed
import ai.flutterclaw.fc_native.VoiceFault
import ai.flutterclaw.fc_native.VoiceHostApi
import ai.flutterclaw.fc_native.VoiceReached
import ai.flutterclaw.fc_native.VoiceStarted
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.reporting
import android.os.Handler
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * Reads aloud. An engine is a process of its own, which lives as long as somebody holds it. So it is
 * started when there is something to say and let go after a minute of silence. Main thread only.
 */
internal class Speaker(
    private val main: Handler,
    private val worker: CoroutineDispatcher = Dispatchers.IO,
    private val open: suspend (VoiceMachine.Listener) -> VoiceMachine?,
) : VoiceHostApi, VoiceMachine.Listener {
    /** A sentence can be too long for the engine, which then gets it in pieces. */
    private class Given(val beginnings: List<Int>) {
        var hasStarted = false
    }

    private val outbox = EventOutbox<VoiceEvent>(keepsUnheard = false)
    private val turn = Mutex()
    private var machine: VoiceMachine? = null
    private val given = LinkedHashMap<String, Given>()

    /** Counts up whenever everything given is void. */
    private var run = 0

    override fun events() = outbox.events

    override suspend fun voices(): List<NativeVoice> = inTurn {
        ask(VoiceMachine::voices).ifEmpty { throw Failures.unsupported("No voice is installed") }
    }

    override suspend fun speak(sentence: NativeSentence) {
        val mine = run
        inTurn {
            if (mine != run) return
            if (!ask { it.choose(sentence.voiceId, sentence.language) }) {
                throw Failures.unsupported("There is no voice for ${sentence.language}")
            }
            // Handed over here and not on the worker, so that nothing can come after a stop.
            if (mine == run) say(sentence)
        }
    }

    private fun say(sentence: NativeSentence) {
        val machine = machine ?: return
        val text = sentence.text
        val beginnings = beginnings(text, machine.longest)
        given[sentence.id] = Given(beginnings)
        for ((index, start) in beginnings.withIndex()) {
            val piece = text.substring(start, beginnings.getOrElse(index + 1) { text.length })
            if (machine.say(piece, "${sentence.id}$SEPARATOR$index", sentence.speed.toFloat())) continue
            given.remove(sentence.id)
            lose()
            throw Failures.failed("The voice did not take the sentence")
        }
    }

    override fun stop() {
        run++
        given.clear()
        machine?.stop()
        restLater()
    }

    /** Dart is gone, and with it everybody who could want to hear something. */
    fun end() {
        stop()
        close()
    }

    /** One after the other, so that sentences keep their order while the engine starts. */
    private suspend inline fun <T> inTurn(work: () -> T): T = turn.withLock {
        main.removeCallbacks(rest)
        try {
            reporting(work)
        } finally {
            restLater()
        }
    }

    /**
     * Asks the engine. Where it is gone, because it crashed or was updated, or where the user has
     * chosen another one meanwhile, a new one is started.
     */
    private suspend fun <T : Any> ask(question: (VoiceMachine) -> T?): T {
        if (given.isEmpty() && machine?.isCurrent == false) close()
        machine?.let { kept ->
            withContext(worker) { question(kept) }?.let { return it }
            // Dart can have ended meanwhile, and closed it.
            if (machine === kept) lose()
        }
        val made = open(this) ?: throw Failures.unsupported("This phone has no voice that answers")
        machine = made
        return withContext(worker) { question(made) } ?: run {
            if (machine === made) lose()
            throw Failures.failed("The voice does not answer")
        }
    }

    /** What the engine still had is never read. */
    private fun lose() {
        val lost = given.keys.toList()
        given.clear()
        lost.forEach { outbox.send(VoiceFailed(it, VoiceFault.FAILED)) }
        close()
    }

    private fun close() {
        main.removeCallbacks(rest)
        machine?.close()
        machine = null
    }

    private val rest = Runnable { if (given.isEmpty() && !turn.isLocked) close() }

    private fun restLater() {
        main.removeCallbacks(rest)
        if (machine != null && given.isEmpty()) main.postDelayed(rest, SILENCE_MILLIS)
    }

    override fun onStarted(name: String) = about(name) { id, _ ->
        if (hasStarted) return@about
        hasStarted = true
        outbox.send(VoiceStarted(id))
    }

    override fun onReached(name: String, from: Int, to: Int) = about(name) { id, piece ->
        val start = beginnings[piece]
        outbox.send(VoiceReached(id, (start + from).toLong(), (start + to).toLong()))
    }

    override fun onEnded(name: String) = about(name) { id, piece ->
        if (piece < beginnings.lastIndex) return@about
        given.remove(id)
        outbox.send(VoiceEnded(id))
        restLater()
    }

    override fun onFailed(name: String, fault: VoiceFault) = about(name) { id, _ ->
        given.remove(id)
        outbox.send(VoiceFailed(id, fault))
        restLater()
    }

    /** Nothing for what was stopped before. */
    private fun about(name: String, tell: Given.(id: String, piece: Int) -> Unit) {
        main.post {
            val id = name.substringBeforeLast(SEPARATOR)
            given[id]?.tell(id, name.substringAfterLast(SEPARATOR).toInt())
        }
    }

    private companion object {
        const val SEPARATOR = '/'
        const val SILENCE_MILLIS = 60_000L
    }
}
