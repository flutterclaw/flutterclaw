package ai.flutterclaw.fc_native.builtin

import com.google.mlkit.genai.common.FunctionArgValue
import com.google.mlkit.genai.schema.tools.FunctionSchema
import com.google.mlkit.genai.schema.tools.FunctionType
import org.json.JSONArray
import org.json.JSONObject

/** Between the JSON of our tools and the types of ML Kit. */
internal object NanoTools {
    fun schema(json: JSONObject): FunctionSchema {
        val properties = json.optJSONObject("properties")
        val type = typeOf(json)
        return FunctionSchema(
            type = type,
            description = json.optString("description").ifEmpty { null },
            properties = properties?.let { all -> all.keys().asSequence().associateWith { schema(all.getJSONObject(it)) } },
            required = strings(json.optJSONArray("required")),
            // Only words can be listed.
            enum = if (type == FunctionType.STRING) strings(json.optJSONArray("enum")) else null,
            items = json.optJSONObject("items")?.let(::schema),
        )
    }

    /** The first one that is not null, when there are several. */
    private fun typeOf(json: JSONObject): Int {
        val name = when (val type = json.opt("type")) {
            is JSONArray -> strings(type)?.firstOrNull { it != "null" }
            is String -> type
            else -> if (json.has("properties")) "object" else null
        }
        return when (name) {
            "object" -> FunctionType.OBJECT
            "array" -> FunctionType.ARRAY
            "integer" -> FunctionType.INTEGER
            "number" -> FunctionType.NUMBER
            "boolean" -> FunctionType.BOOLEAN
            else -> FunctionType.STRING
        }
    }

    private fun strings(list: JSONArray?): List<String>? =
        list?.let { all -> List(all.length()) { all.get(it).toString() } }?.ifEmpty { null }

    fun arguments(json: JSONObject): Map<String, FunctionArgValue> =
        json.keys().asSequence().mapNotNull { key -> argument(json.get(key))?.let { key to it } }.toMap()

    private fun argument(value: Any): FunctionArgValue? = when (value) {
        is String -> FunctionArgValue.StringValue(value)
        is Boolean -> FunctionArgValue.BoolValue(value)
        is Int -> FunctionArgValue.IntValue(value)
        is Long -> FunctionArgValue.LongValue(value)
        is Number -> FunctionArgValue.DoubleValue(value.toDouble())
        is JSONObject -> FunctionArgValue.MapValue(arguments(value))
        is JSONArray -> FunctionArgValue.ListValue(List(value.length()) { value.get(it) }.mapNotNull(::argument))
        else -> null
    }

    fun json(arguments: Map<String, FunctionArgValue>) = JSONObject().also { json ->
        for ((name, value) in arguments) json.put(name, json(value))
    }

    private fun json(value: FunctionArgValue): Any = when (value) {
        is FunctionArgValue.StringValue -> value.value
        is FunctionArgValue.BoolValue -> value.value
        is FunctionArgValue.IntValue -> value.value
        is FunctionArgValue.LongValue -> value.value
        is FunctionArgValue.DoubleValue -> value.value
        is FunctionArgValue.MapValue -> json(value.map)
        is FunctionArgValue.ListValue -> JSONArray(value.values.map { json(it) })
        else -> JSONObject.NULL
    }
}
