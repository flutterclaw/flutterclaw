package ai.flutterclaw.fc_native.openmodels

import ai.flutterclaw.fc_native.BuiltInCall
import ai.flutterclaw.fc_native.BuiltInRequest
import ai.flutterclaw.fc_native.BuiltInRole
import ai.flutterclaw.fc_native.BuiltInTool
import org.json.JSONArray
import org.json.JSONObject

/** One message of a chat with an open model. */
internal sealed interface OpenTalk {
    data class Rules(val text: String) : OpenTalk

    data class Asked(val text: String, val images: List<String> = emptyList()) : OpenTalk

    /** What the model said, and the tools it asked for with their arguments. */
    data class Said(val text: String, val calls: List<Pair<String, Map<String, Any?>>>) : OpenTalk

    /** What came of all the tools of one answer, by their names. */
    data class Results(val all: List<Pair<String, String>>) : OpenTalk

    companion object {
        /** The last one is what the model answers. */
        fun of(request: BuiltInRequest): List<OpenTalk> = buildList {
            if (request.system.isNotEmpty()) add(Rules(request.system))
            for (turn in request.turns) {
                when (turn.role) {
                    BuiltInRole.USER -> add(Asked(turn.text, turn.images))

                    BuiltInRole.ASSISTANT ->
                        add(Said(turn.text, turn.calls.map { it.name to plain(JSONObject(it.argumentsJson)) }))

                    BuiltInRole.TOOL -> {
                        val before = (lastOrNull() as? Results)?.also { removeAt(lastIndex) }?.all.orEmpty()
                        add(Results(before + (turn.toolName.orEmpty() to turn.text)))
                    }
                }
            }
            if (isEmpty()) add(Asked(""))
        }

        private fun plain(json: JSONObject): Map<String, Any?> =
            json.keys().asSequence().associateWith { plain(json.get(it)) }

        private fun plain(value: Any): Any? = when (value) {
            JSONObject.NULL -> null
            is JSONObject -> plain(value)
            is JSONArray -> List(value.length()) { plain(value.get(it)) }
            else -> value
        }

        fun call(name: String, arguments: Map<String, Any?>) =
            BuiltInCall("", name, JSONObject(arguments).toString())

        /** Put together as text, because a small model prefers the first arguments and JSONObject loses their order. */
        fun described(tool: BuiltInTool) =
            "{\"name\":${JSONObject.quote(tool.name)},\"description\":${JSONObject.quote(tool.purpose)}," +
                "\"parameters\":${tool.parametersJson}}"
    }
}
