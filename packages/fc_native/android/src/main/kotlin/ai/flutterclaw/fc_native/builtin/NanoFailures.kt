package ai.flutterclaw.fc_native.builtin

import ai.flutterclaw.fc_native.BuiltInFailed
import ai.flutterclaw.fc_native.BuiltInFailure
import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.openmodels.TooLong
import com.google.mlkit.genai.common.GenAiException
import com.google.mlkit.genai.common.GenAiException.ErrorCode

/** What the errors of ML Kit and of the engine for open models mean for Dart. */
internal object NanoFailures {
    val unknown = BuiltInFailure.FAILED

    fun of(id: String, error: Exception): BuiltInFailed {
        if (error is TooLong) return BuiltInFailed(id, BuiltInFailure.TOO_LONG, error.message.orEmpty(), null)
        val known = error as? GenAiException
        val failure = when (known?.errorCode) {
            ErrorCode.REQUEST_TOO_LARGE -> BuiltInFailure.TOO_LONG

            ErrorCode.REQUEST_PROCESSING_ERROR,
            ErrorCode.RESPONSE_PROCESSING_ERROR,
            -> BuiltInFailure.REFUSED

            ErrorCode.BUSY -> BuiltInFailure.BUSY

            ErrorCode.PER_APP_BATTERY_USE_QUOTA_EXCEEDED -> BuiltInFailure.QUOTA

            ErrorCode.BACKGROUND_USE_BLOCKED -> BuiltInFailure.BACKGROUND

            ErrorCode.NOT_AVAILABLE,
            ErrorCode.NEEDS_SYSTEM_UPDATE,
            ErrorCode.FEATURE_NOT_FOUND,
            ErrorCode.AICORE_INCOMPATIBLE,
            -> BuiltInFailure.UNAVAILABLE

            else -> unknown
        }
        val wait = known?.retryDelay?.toMillis()?.takeIf { it > 0 }
        return BuiltInFailed(id, failure, "${known?.errorCode ?: error.javaClass.simpleName}: ${error.message}", wait)
    }

    fun ofDownload(error: Exception): NativeError = when ((error as? GenAiException)?.errorCode) {
        ErrorCode.NOT_ENOUGH_DISK_SPACE -> NativeError("noSpace", "No room for the model")

        ErrorCode.NOT_AVAILABLE,
        ErrorCode.NEEDS_SYSTEM_UPDATE,
        ErrorCode.FEATURE_NOT_FOUND,
        ErrorCode.AICORE_INCOMPATIBLE,
        -> Failures.unsupported(error.message ?: "No model for this phone")

        else -> Failures.failed(error.message)
    }
}
