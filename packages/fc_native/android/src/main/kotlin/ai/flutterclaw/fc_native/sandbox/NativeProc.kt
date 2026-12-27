package ai.flutterclaw.fc_native.sandbox

import android.annotation.SuppressLint
import java.io.IOException

/**
 * Binding of `cpp/native_proc.cpp`. Failures are returned as `-errno`.
 *
 * Works on a desktop JVM too, with a library built for it: [LIBRARY_PROPERTY] names the file.
 */
@SuppressLint("UnsafeDynamicallyLoadedCode") // Only tests on a computer name a file.
internal object NativeProc {
    const val LIBRARY_PROPERTY = "fcproc.library"

    const val POLLIN = 0x01
    const val POLLOUT = 0x04
    const val POLLERR = 0x08
    const val POLLHUP = 0x10

    const val SIGHUP = 1
    const val SIGQUIT = 3
    const val SIGKILL = 9

    const val EINTR = 4
    const val EAGAIN = 11

    init {
        val file: String? = System.getProperty(LIBRARY_PROPERTY)
        if (file == null) System.loadLibrary("fcproc") else System.load(file)
    }

    @JvmStatic
    external fun spawn(argv: Array<ByteArray>, environment: Array<ByteArray>): IntArray

    @JvmStatic
    external fun pipe(): IntArray

    @JvmStatic
    external fun poll(fds: IntArray, events: IntArray, timeoutMillis: Int): Int

    @JvmStatic
    external fun read(fd: Int, buffer: ByteArray): Int

    @JvmStatic
    external fun write(fd: Int, buffer: ByteArray, offset: Int, length: Int): Int

    @JvmStatic
    external fun close(fd: Int): Int

    @JvmStatic
    external fun kill(pid: Int, signal: Int): Int

    @JvmStatic
    external fun waitFor(pid: Int): Int

    /** The array, or an exception if it holds an error. */
    fun check(result: IntArray, what: String): IntArray {
        if (result.size == 1) throw IOException("$what failed with errno ${-result[0]}")
        return result
    }
}
