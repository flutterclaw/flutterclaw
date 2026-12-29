package ai.flutterclaw.fc_native.line

/**
 * The microphone and the loudspeaker of a call. [read] and [write] block and have a thread each;
 * the others come from any and end what blocks.
 */
internal interface LineSound {
    /** Fills [buffer] with what is heard. False when the microphone does not work any more. */
    fun read(buffer: ByteArray): Boolean

    /** Hands [count] bytes over once there is room. False when that is not possible any more. */
    fun write(sound: ByteArray, from: Int, count: Int): Boolean

    /**
     * As many bytes as are waiting to be heard at most. Whoever has written so much silence knows that
     * everything before it was heard.
     */
    val waiting: Int

    /** Forgets what is waiting. */
    fun flush()

    /** Silence in both directions. [read] and [write] return, and are not called again. */
    fun end()

    /** Gives back what it holds. Only after [read] and [write] have returned. */
    fun release()
}
