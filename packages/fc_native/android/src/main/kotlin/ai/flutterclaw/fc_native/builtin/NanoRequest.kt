package ai.flutterclaw.fc_native.builtin

import ai.flutterclaw.fc_native.BuiltInRequest
import ai.flutterclaw.fc_native.BuiltInRole
import ai.flutterclaw.fc_native.BuiltInTurn
import com.google.mlkit.genai.common.ExperimentalGenAiApi
import com.google.mlkit.genai.common.FunctionCall
import com.google.mlkit.genai.prompt.Content
import com.google.mlkit.genai.prompt.FunctionCallPart
import com.google.mlkit.genai.prompt.FunctionResponsePart
import com.google.mlkit.genai.prompt.GenerateContentRequest
import com.google.mlkit.genai.prompt.Part
import com.google.mlkit.genai.prompt.SystemInstruction
import com.google.mlkit.genai.prompt.TextPart
import com.google.mlkit.genai.schema.tools.FunctionDeclaration
import org.json.JSONObject

/** What this version of Gemini Nano can do. */
internal data class NanoSkills(val contextWindow: Int, val hasSystemPrompt: Boolean, val hasTools: Boolean)

/** Turns a question into one that ML Kit understands. */
@OptIn(ExperimentalGenAiApi::class)
internal object NanoRequest {
    fun of(request: BuiltInRequest, skills: NanoSkills): GenerateContentRequest {
        val instructions = request.system.takeIf { it.isNotBlank() }
        val before = instructions.takeUnless { skills.hasSystemPrompt }
        val builder = GenerateContentRequest.Builder(contents(request.turns, before, skills.hasTools))
        if (skills.hasSystemPrompt) builder.systemInstruction = instructions?.let(::SystemInstruction)
        // It takes nothing above 1.
        builder.temperature = request.temperature?.toFloat()?.coerceIn(0f, 1f)
        // Without a limit of ours, that of the system can be very low.
        builder.maxOutputTokens = request.maxOutputTokens?.toInt() ?: (skills.contextWindow / 4)
        if (skills.hasTools && request.tools.isNotEmpty()) {
            builder.setTools(
                request.tools.map {
                    FunctionDeclaration(it.name, it.purpose, NanoTools.schema(JSONObject(it.parametersJson)))
                },
            )
        }
        return builder.build()
    }

    /** The user and the model take turns, so messages of the same one become one. */
    private fun contents(turns: List<BuiltInTurn>, before: String?, hasTools: Boolean): List<Content> {
        val all = mutableListOf<Pair<Int, MutableList<Part>>>()
        if (before != null) all += Content.Role.USER to mutableListOf<Part>(TextPart(before))
        for (turn in turns) {
            val role = if (turn.role == BuiltInRole.ASSISTANT) Content.Role.MODEL else Content.Role.USER
            val parts = partsOf(turn, hasTools)
            if (parts.isEmpty()) continue
            val last = all.lastOrNull()
            if (last?.first == role) last.second += parts else all += role to parts.toMutableList()
        }
        return all.map { (role, parts) ->
            Content.Builder().role(role).also { parts.forEach(it::addPart) }.build()
        }
    }

    private fun partsOf(turn: BuiltInTurn, hasTools: Boolean): List<Part> {
        val name = turn.toolName
        if (turn.role == BuiltInRole.TOOL && name != null) {
            // A chat that another model has begun.
            if (!hasTools) return listOf(TextPart("Result of $name:\n${turn.text}"))
            return listOf(FunctionResponsePart(turn.callId.orEmpty(), name, mapOf("result" to turn.text)))
        }
        return buildList {
            if (turn.text.isNotBlank()) add(TextPart(turn.text))
            if (hasTools) {
                turn.calls.mapTo(this) {
                    FunctionCallPart(FunctionCall(it.name, NanoTools.arguments(JSONObject(it.argumentsJson)), it.id))
                }
            }
        }
    }
}
