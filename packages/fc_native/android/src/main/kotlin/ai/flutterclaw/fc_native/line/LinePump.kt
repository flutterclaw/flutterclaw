package ai.flutterclaw.fc_native.line

import android.os.Process
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/**
 * Moves the sound of one call with two threads: one waits for the microphone, the other for the
 * loudspeaker. Models speak faster than anybody listens, so what they say waits here and not in the
 * loudspeaker, and can be hushed at once.
 */
internal class LinePump(private val sound: LineSound, private val listener: Listener) {
    /** Called on the threads of the pump. */
    class Listener(
        val onHeard: (LinePump, ByteArray) -> Unit,
        val onQuiet: (LinePump) -> Unit,
        val onBroken: (LinePump, String) -> Unit,
    )

    /** Those still at work. The last one gives the sound back. */
    private val threads = AtomicInteger(2)

    /** What was hushed carries the number of an earlier [run]. */
    private class Piece(val pcm: ByteArray, val run: Int)

    private val pieces = LinkedBlockingQueue<Piece>()

    @Volatile
    private var run = 0

    @Volatile
    private var isOver = false

    @Volatile
    var isMuted = false

    fun start() {
        thread(name = "call-ear") { guarded(::listen) }
        thread(name = "call-mouth") { guarded(::speak) }
    }

    fun play(pcm: ByteArray) {
        if (pcm.isNotEmpty()) pieces += Piece(pcm, run)
    }

    fun hush() {
        run++
        sound.flush()
    }

    fun close() {
        isOver = true
        // Wakes the thread that waits for something to say.
        pieces += Piece(ByteArray(0), run)
        sound.end()
    }

    private fun guarded(work: () -> String?) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        val problem = try {
            work()
        } catch (error: RuntimeException) {
            // The system throws it when the sound is closed in the middle of a call, and else too.
            "${error.javaClass.simpleName}: ${error.message}"
        }
        if (problem != null && !isOver) listener.onBroken(this, problem)
        if (threads.decrementAndGet() == 0) sound.release()
    }

    private fun listen(): String? {
        val buffer = ByteArray(HEARD_BYTES)
        while (!isOver) {
            if (!sound.read(buffer)) return "The microphone ended"
            if (!isMuted && !isOver) listener.onHeard(this, buffer.copyOf())
        }
        return null
    }

    private fun speak(): String? {
        var isSpeaking = false
        while (!isOver) {
            val piece = if (isSpeaking) pieces.poll(GAP_MILLIS, TimeUnit.MILLISECONDS) else pieces.take()
            if (piece != null) {
                isSpeaking = isSpeaking || piece.run == run
                if (!write(piece)) return "The loudspeaker ended"
                continue
            }
            if (!write(Piece(ByteArray(sound.waiting), run))) return "The loudspeaker ended"
            if (pieces.isNotEmpty()) continue
            isSpeaking = false
            if (!isOver) listener.onQuiet(this)
        }
        return null
    }

    /** In small steps, so that little is left to be heard after [hush]. */
    private fun write(piece: Piece): Boolean {
        for (from in piece.pcm.indices step SPOKEN_BYTES) {
            if (isOver || piece.run != run) return true
            val count = minOf(SPOKEN_BYTES, piece.pcm.size - from)
            if (!sound.write(piece.pcm, from, count)) return false
        }
        return true
    }

    companion object {
        /** 40 milliseconds of 16000 samples per second. */
        const val HEARD_BYTES = 1280

        /** 40 milliseconds of 24000 samples per second. */
        private const val SPOKEN_BYTES = 1920

        /** The network may bring the next words a little late. */
        private const val GAP_MILLIS = 150L
    }
}
