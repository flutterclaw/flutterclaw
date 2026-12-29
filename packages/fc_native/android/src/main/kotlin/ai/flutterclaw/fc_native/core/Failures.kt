package ai.flutterclaw.fc_native.core

import ai.flutterclaw.fc_native.NativeError
import android.content.ActivityNotFoundException
import java.io.IOException

/** The codes Dart knows. Every message is written for a developer and never shown as it is. */
object Failures {
    fun failed(message: String?) = NativeError("failed", message ?: "Unknown error")

    fun permission(message: String) = NativeError("permission", message)

    fun unsupported(message: String) = NativeError("unsupported", message)

    fun notFound(message: String) = NativeError("notFound", message)

    fun tooLarge(message: String) = NativeError("tooLarge", message)

    fun protected(message: String) = NativeError("protected", message)

    /** Android refuses to start something while the app is not on screen. */
    fun background(message: String) = NativeError("background", message)
}

/**
 * Runs [block] and turns what the system throws into an error that Dart can handle. Without it
 * the channel would send a stack trace.
 */
inline fun <T> reporting(block: () -> T): T = try {
    block()
} catch (error: SecurityException) {
    throw Failures.permission(error.message ?: "Not allowed")
} catch (error: ActivityNotFoundException) {
    throw Failures.unsupported("Nothing on this phone opens it")
} catch (error: IllegalStateException) {
    // Cancelling a coroutine is one of these and must stay what it is.
    if (error is java.util.concurrent.CancellationException) throw error
    throw Failures.failed(error.message)
} catch (error: IllegalArgumentException) {
    throw Failures.failed(error.message)
} catch (error: IOException) {
    throw Failures.failed(error.message)
}
