package ai.flutterclaw.fc_native.openmodels

import ai.flutterclaw.fc_native.BuiltInCall
import ai.flutterclaw.fc_native.BuiltInRequest
import ai.flutterclaw.fc_native.BuiltInTool
import ai.flutterclaw.fc_native.OpenModel
import android.util.Log
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.Content
import com.google.ai.edge.litertlm.Contents
import com.google.ai.edge.litertlm.Conversation
import com.google.ai.edge.litertlm.ConversationConfig
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import com.google.ai.edge.litertlm.ExperimentalApi
import com.google.ai.edge.litertlm.ExperimentalFlags
import com.google.ai.edge.litertlm.LiteRtLmJniException
import com.google.ai.edge.litertlm.LogSeverity
import com.google.ai.edge.litertlm.Message
import com.google.ai.edge.litertlm.OpenApiTool
import com.google.ai.edge.litertlm.SamplerConfig
import com.google.ai.edge.litertlm.SpeculativeDecodingConfig
import com.google.ai.edge.litertlm.SpeculativeDecodingMode
import com.google.ai.edge.litertlm.ThinkingConfig
import com.google.ai.edge.litertlm.ToolCall
import com.google.ai.edge.litertlm.tool
import kotlin.random.Random
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.buffer
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn

/** LiteRT-LM on the graphics chip, or on the processor where the driver of the chip does not know enough. */
@OptIn(ExperimentalApi::class)
internal class LiteRtEngine(model: OpenModel) : OpenEngine {
    private val engine: Engine

    init {
        Engine.setNativeMinLogSeverity(LogSeverity.ERROR)
        ExperimentalFlags.enableBenchmark = true
        engine = try {
            open(model, Backend.GPU())
        } catch (error: LiteRtLmJniException) {
            Log.w(TAG, "The graphics chip cannot run it: ${error.message}")
            open(model, Backend.CPU())
        }
    }

    private fun open(model: OpenModel, backend: Backend) = Engine(
        EngineConfig(
            modelPath = model.path,
            backend = backend,
            visionBackend = if (model.seesImages) backend else null,
            maxNumTokens = model.contextWindow.toInt(),
            cacheDir = model.cacheDirectory,
            // Guessing pays less in other languages than English. It stops where it does not pay.
            speculativeDecodingConfig = if (model.looksAhead) {
                SpeculativeDecodingConfig(SpeculativeDecodingMode.ADAPTIVE)
            } else {
                null
            },
        ),
    ).apply { initialize() }

    override fun answer(request: BuiltInRequest, model: OpenModel) = flow {
        val messages = OpenTalk.of(request).map(::messageOf)
        val limit = request.maxOutputTokens?.toInt()
        val calls = mutableListOf<BuiltInCall>()
        var isFull = false
        val conversation = engine.createConversation(config(request, model, messages.dropLast(1)))
        var isRunning = true
        try {
            // Without room for all, pieces would be lost while the screen is busy.
            conversation.sendMessageStream(messages.last(), maxOutputToken = limit).buffer(Channel.UNLIMITED).collect {
                it.toolCalls.mapTo(calls) { call -> OpenTalk.call(call.name, call.arguments) }
                if (it.finishReason == "max_tokens") isFull = true
                emit(OpenText(it.contents.toString()))
            }
            isRunning = false
            emit(measured(conversation, calls, isFull, limit))
        } catch (error: LiteRtLmJniException) {
            isRunning = false
            throw if (TooLong.isMeantBy(error.message)) TooLong(error.message.orEmpty()) else error
        } finally {
            if (isRunning) conversation.cancelProcess()
            conversation.close()
        }
    }.flowOn(Dispatchers.IO)

    private fun config(request: BuiltInRequest, model: OpenModel, before: List<Message>) = ConversationConfig(
        initialMessages = before,
        tools = request.tools.map { tool(Described(it)) },
        samplerConfig = SamplerConfig(
            topK = model.topK.toInt(),
            topP = model.topP,
            temperature = request.temperature ?: model.temperature,
            seed = Random.nextInt(1, Int.MAX_VALUE),
        ),
        automaticToolCalling = false,
        // It would fill half of the window, and does not make the use of tools better.
        thinkingConfig = ThinkingConfig(enableThinking = false),
    )

    private fun measured(conversation: Conversation, calls: List<BuiltInCall>, isFull: Boolean, limit: Int?) =
        conversation.getBenchmarkInfo().let {
            OpenAnswer(
                calls = calls,
                isCut = isFull || it.lastDecodeTokenCount >= (limit ?: Int.MAX_VALUE),
                inputTokens = it.lastPrefillTokenCount,
                outputTokens = it.lastDecodeTokenCount,
                readPerSecond = it.lastPrefillTokensPerSecond,
                writtenPerSecond = it.lastDecodeTokensPerSecond,
            )
        }

    override fun close() = engine.close()

    /** The model may ask for it, and our own runtime runs it. */
    private class Described(private val tool: BuiltInTool) : OpenApiTool {
        override fun getToolDescriptionJsonString(): String = OpenTalk.described(tool)

        override fun execute(paramsJsonString: String): String = error("Tools run elsewhere")
    }

    private companion object {
        const val TAG = "fc.openmodels"
    }
}

private fun messageOf(part: OpenTalk) = when (part) {
    is OpenTalk.Rules -> Message.system(part.text)

    is OpenTalk.Asked -> Message.user(
        // The pictures go first, as the models were taught.
        Contents.of(
            part.images.map { Content.ImageFile(it) } +
                listOfNotNull(part.text.takeIf { it.isNotEmpty() || part.images.isEmpty() }?.let { Content.Text(it) }),
        ),
    )

    is OpenTalk.Said -> Message.model(
        if (part.text.isEmpty()) Contents.of(emptyList()) else Contents.of(part.text),
        part.calls.map { (name, arguments) -> ToolCall(name, arguments) },
    )

    is OpenTalk.Results -> Message.tool(Contents.of(part.all.map { (name, text) -> Content.ToolResponse(name, text) }))
}
