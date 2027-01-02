package ai.flutterclaw.fc_native.builtin

import ai.flutterclaw.fc_native.BuiltInCall
import ai.flutterclaw.fc_native.BuiltInRequest
import ai.flutterclaw.fc_native.BuiltInRole
import ai.flutterclaw.fc_native.BuiltInTool
import ai.flutterclaw.fc_native.BuiltInTurn
import ai.flutterclaw.fc_native.PhoneTest
import com.google.mlkit.genai.prompt.Content
import com.google.mlkit.genai.prompt.FunctionCallPart
import com.google.mlkit.genai.prompt.FunctionResponsePart
import com.google.mlkit.genai.prompt.TextPart
import com.google.mlkit.genai.schema.tools.FunctionType
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue
import org.json.JSONObject
import org.junit.Test

class NanoRequestTest : PhoneTest() {
    private val able = NanoSkills(contextWindow = 4000, hasSystemPrompt = true, hasTools = true)
    private val plain = NanoSkills(contextWindow = 4000, hasSystemPrompt = false, hasTools = false)

    private fun turn(role: BuiltInRole, text: String, calls: List<BuiltInCall> = emptyList()) =
        BuiltInTurn(role, text, calls, images = emptyList())

    private val question = BuiltInRequest(
        id = "a",
        system = "Be kind.",
        turns = listOf(
            turn(BuiltInRole.USER, "Hello"),
            turn(BuiltInRole.USER, "Tea in five minutes"),
            turn(BuiltInRole.ASSISTANT, "", listOf(BuiltInCall("c", "notify", """{"title":"Tea","in_minutes":5}"""))),
            BuiltInTurn(BuiltInRole.TOOL, "done", emptyList(), "c", "notify", emptyList()),
        ),
        tools = listOf(
            BuiltInTool(
                "notify",
                "Reminds the user",
                """{"type":"object","properties":{"title":{"type":"string"},"kind":{"enum":["a","b"]},
                    "in_minutes":{"type":["integer","null"],"description":"From now"},
                    "days":{"type":"array","items":{"type":"integer","enum":[1,2]}}},"required":["title"]}""",
            ),
        ),
        temperature = 1.5,
    )

    @Test
    fun `the user and the model take turns`() {
        val request = NanoRequest.of(question, able)
        assertEquals("Be kind.", request.systemInstruction?.textString)
        assertEquals(listOf(Content.Role.USER, Content.Role.MODEL, Content.Role.USER), request.contents.map { it.role })
        assertEquals(listOf("Hello", "Tea in five minutes"), request.contents[0].parts.map { (it as TextPart).textString })
        val call = assertIs<FunctionCallPart>(request.contents[1].parts.single()).functionCall
        assertEquals("""{"title":"Tea","in_minutes":5}""", NanoTools.json(call.arguments).toString())
        val result = assertIs<FunctionResponsePart>(request.contents[2].parts.single())
        assertEquals("notify", result.name)
        assertEquals("done", result.response["result"])
        assertEquals(1000, request.maxOutputTokens)
        assertEquals(1f, request.temperature)
    }

    @Test
    fun `an older model gets words instead of instructions and tools`() {
        val request = NanoRequest.of(question, plain)
        assertNull(request.systemInstruction)
        val said = request.contents.single()
        assertEquals("Be kind.", (said.parts.first() as TextPart).textString)
        assertEquals("Result of notify:\ndone", (said.parts.last() as TextPart).textString)
    }

    @Test
    fun `a schema keeps what the model has to know`() {
        val schema = NanoTools.schema(JSONObject(question.tools.single().parametersJson))
        assertEquals(FunctionType.OBJECT, schema.type)
        assertEquals(listOf("title"), schema.required)
        val properties = schema.properties!!
        assertEquals(listOf("a", "b"), properties.getValue("kind").enum)
        assertEquals(FunctionType.INTEGER, properties.getValue("in_minutes").type)
        assertEquals("From now", properties.getValue("in_minutes").description)
        val days = properties.getValue("days").items!!
        assertEquals(FunctionType.INTEGER, days.type)
        assertNull(days.enum)
    }

    @Test
    fun `arguments come back as they went`() {
        val json = """{"a":[1,2.5,true],"b":{"c":"d"}}"""
        assertEquals(json, NanoTools.json(NanoTools.arguments(JSONObject(json))).toString())
        assertTrue(NanoTools.arguments(JSONObject("""{"a":null}""")).isEmpty())
    }
}
