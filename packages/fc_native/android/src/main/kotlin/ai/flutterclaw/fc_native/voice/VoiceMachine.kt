package ai.flutterclaw.fc_native.voice

import ai.flutterclaw.fc_native.NativeVoice
import ai.flutterclaw.fc_native.VoiceFault

/** A speech engine that runs. */
internal interface VoiceMachine {
    /** Each text has a name, and what happens to it is told on any thread. */
    interface Listener {
        fun onStarted(name: String)

        fun onReached(name: String, from: Int, to: Int)

        fun onEnded(name: String)

        fun onFailed(name: String, fault: VoiceFault)
    }

    /** False when the user has chosen another engine in the settings of the phone. */
    val isCurrent: Boolean

    /** How many letters it takes in one text. */
    val longest: Int

    /** The best first, or null when the engine is gone. Takes a while. */
    fun voices(): List<NativeVoice>?

    /**
     * The voice for what [say] gets from now on. False when there is none for the language, null
     * when the engine is gone. Takes a while.
     */
    fun choose(voiceId: String?, language: String): Boolean?

    /** Reads [text] after everything given before. False when the engine does not take it. */
    fun say(text: String, name: String, speed: Float): Boolean

    fun stop()

    fun close()
}
