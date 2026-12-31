package ai.flutterclaw.fc_native.builtin

import ai.flutterclaw.fc_native.BuiltInAnswered
import ai.flutterclaw.fc_native.BuiltInCall
import ai.flutterclaw.fc_native.BuiltInReadiness
import ai.flutterclaw.fc_native.BuiltInRequest
import ai.flutterclaw.fc_native.BuiltInStatus
import com.google.mlkit.genai.common.DownloadStatus
import com.google.mlkit.genai.common.ExperimentalGenAiApi
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.common.GenAiException
import com.google.mlkit.genai.prompt.Candidate
import com.google.mlkit.genai.prompt.Feature
import com.google.mlkit.genai.prompt.Generation
import com.google.mlkit.genai.prompt.UsageMetadata
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.transform

/** Gemini Nano, which belongs to Android and is shared by all apps. ML Kit is only the way to it. */
@OptIn(ExperimentalGenAiApi::class)
internal class GeminiNano : BuiltInModel {
    private val model = Generation.getClient()

    /** Known once the model is here. It stays the same as long as the process lives. */
    private var skills: NanoSkills? = null

    override suspend fun status(): BuiltInStatus {
        val readiness = when (model.checkStatus()) {
            FeatureStatus.AVAILABLE -> BuiltInReadiness.READY
            FeatureStatus.DOWNLOADING -> BuiltInReadiness.LOADING
            FeatureStatus.DOWNLOADABLE -> BuiltInReadiness.MISSING
            else -> BuiltInReadiness.NONE
        }
        val skills = if (readiness == BuiltInReadiness.READY) look() else null
        return BuiltInStatus(readiness, (skills?.contextWindow ?: 0).toLong(), skills?.hasTools ?: false)
    }

    private suspend fun look(): NanoSkills = skills ?: run {
        // An older one does not know the question.
        val features = try {
            model.getAvailableFeatures()
        } catch (_: GenAiException) {
            emptyList()
        }
        NanoSkills(
            contextWindow = model.getTokenLimit(),
            hasSystemPrompt = Feature.SYSTEM_PROMPT in features,
            hasTools = Feature.FUNCTION_CALLING in features,
        ).also { skills = it }
    }

    override fun answer(request: BuiltInRequest) = flow {
        val calls = mutableListOf<BuiltInCall>()
        var isCut = false
        var usage: UsageMetadata? = null
        model.generateContentStream(NanoRequest.of(request, look())).collect { piece ->
            usage = piece.usageMetadata ?: usage
            val candidate = piece.candidates.firstOrNull() ?: return@collect
            if (candidate.finishReason == Candidate.FinishReason.MAX_TOKENS) isCut = true
            candidate.functionCalls.orEmpty().mapTo(calls) {
                BuiltInCall(it.id.orEmpty(), it.name, NanoTools.json(it.arguments).toString())
            }
            BuiltIn.text(request.id, candidate.text)?.let { emit(it) }
        }
        emit(
            BuiltInAnswered(
                request.id,
                calls,
                isCut,
                usage?.promptTokenCount?.toLong(),
                usage?.candidatesTokenCount?.toLong(),
            ),
        )
    }

    override fun download() = flow {
        var whole = 0L
        model.download().transform { status ->
            when (status) {
                is DownloadStatus.DownloadStarted -> {
                    whole = status.bytesToDownload
                    emit(if (whole > 0) 0.0 else null)
                }

                is DownloadStatus.DownloadProgress ->
                    emit(if (whole > 0) (status.totalBytesDownloaded.toDouble() / whole).coerceIn(0.0, 1.0) else null)

                is DownloadStatus.DownloadFailed -> throw status.e

                else -> emit(1.0)
            }
        }.collect { emit(it) }
    }
}
