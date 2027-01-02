package ai.flutterclaw.fc_native.openmodels

import ai.flutterclaw.fc_native.BuiltInAnswered
import ai.flutterclaw.fc_native.BuiltInCall
import ai.flutterclaw.fc_native.BuiltInEvent
import ai.flutterclaw.fc_native.BuiltInRequest
import ai.flutterclaw.fc_native.BuiltInRole
import ai.flutterclaw.fc_native.BuiltInText
import ai.flutterclaw.fc_native.BuiltInTool
import ai.flutterclaw.fc_native.BuiltInTurn
import ai.flutterclaw.fc_native.OpenModel
import ai.flutterclaw.fc_native.OpenModelAbility
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
class OpenModelsTest {
    private val log = mutableListOf<String>()
    private var says: () -> Flow<OpenPiece> = {
        flowOf(OpenText("Hi"), OpenText(""), OpenAnswer(inputTokens = 3, outputTokens = 1, writtenPerSecond = 40.0))
    }

    private inner class Loaded(private val path: String) : OpenEngine {
        init {
            log += "load $path"
        }

        override fun answer(request: BuiltInRequest, model: OpenModel) = says()

        override fun close() {
            log += "close $path"
        }
    }

    private fun TestScope.models() = OpenModels(
        backgroundScope,
        OpenModelAbility(true, 12_000_000_000),
        worker = StandardTestDispatcher(testScheduler),
    ) { Loaded(it.path) }

    private fun model(path: String) = OpenModel(path, "cache", false, 4096, false, 20, 0.8, 0.7)

    private fun question(turns: List<BuiltInTurn> = emptyList()) = BuiltInRequest("a", "Be kind.", turns, emptyList())

    private suspend fun OpenModels.ask(path: String): List<BuiltInEvent> = answer(question(), model(path)).toList()

    @Test
    fun `an answer says how fast it came`() = runTest {
        val events = models().ask("a")
        assertEquals(BuiltInText("a", "Hi"), events.first())
        val end = assertIs<BuiltInAnswered>(events.last())
        assertEquals(2, events.size)
        assertEquals(3, end.inputTokens)
        assertEquals(40.0, end.speed?.writtenPerSecond)
    }

    @Test
    fun `one model stays in memory until another is asked or nobody asks`() = runTest {
        val models = models()
        models.ask("a")
        models.ask("a")
        models.ask("b")
        assertEquals(listOf("load a", "close a", "load b"), log)
        advanceTimeBy(2.minutes)
        models.ask("b")
        advanceTimeBy(2.minutes)
        assertEquals(3, log.size)
        advanceTimeBy(2.minutes)
        assertEquals("close b", log.last())
        models.ask("b")
        models.memoryLow()
        runCurrent()
        assertEquals("close b", log.last())
    }

    @Test
    fun `questions wait for each other, and one can be called off`() = runTest {
        val models = models()
        val isAsked = CompletableDeferred<Unit>()
        says = {
            flow {
                isAsked.complete(Unit)
                awaitCancellation()
            }
        }
        val endless = launch { models.ask("a") }
        isAsked.await()
        says = { flowOf(OpenAnswer()) }
        val next = launch { models.ask("a") }
        models.memoryLow()
        runCurrent()
        assertTrue(next.isActive)
        endless.cancel()
        next.join()
        // Calling off is no reason to load it again.
        assertEquals(listOf("load a"), log)
    }

    @Test
    fun `after a failure it starts anew, unless the question was too long`() = runTest {
        val models = models()
        says = { flow { throw TooLong("x") } }
        assertFailsWith<TooLong> { models.ask("a") }
        assertEquals(listOf("load a"), log)
        says = { flow { throw IllegalStateException("x") } }
        assertFailsWith<IllegalStateException> { models.ask("a") }
        assertEquals(listOf("load a", "close a"), log)
    }

    @Test
    fun `a chat is told message by message`() {
        val call = BuiltInCall("1", "notify", "{\"n\":[1]}")
        val talk = OpenTalk.of(
            question(
                listOf(
                    BuiltInTurn(BuiltInRole.USER, "Tea?", emptyList(), images = emptyList()),
                    BuiltInTurn(BuiltInRole.ASSISTANT, "", listOf(call, call), images = emptyList()),
                    BuiltInTurn(BuiltInRole.TOOL, "done", emptyList(), "1", "notify", emptyList()),
                    BuiltInTurn(BuiltInRole.TOOL, "too", emptyList(), "1", "notify", emptyList()),
                ),
            ),
        )
        val asked = "notify" to mapOf("n" to listOf(1))
        assertEquals(
            listOf(
                OpenTalk.Rules("Be kind."),
                OpenTalk.Asked("Tea?"),
                OpenTalk.Said("", listOf(asked, asked)),
                OpenTalk.Results(listOf("notify" to "done", "notify" to "too")),
            ),
            talk,
        )
        assertEquals("{\"n\":[1]}", OpenTalk.call(asked.first, asked.second).argumentsJson)
    }

    @Test
    fun `the arguments of a tool keep their order`() {
        val schema = "{\"type\":\"object\",\"properties\":{\"b\":{},\"a\":{}}}"
        assertEquals(
            "{\"name\":\"notify\",\"description\":\"Say \\\"it\\\"\",\"parameters\":$schema}",
            OpenTalk.described(BuiltInTool("notify", "Say \"it\"", schema)),
        )
    }

    @Test
    fun `a full window is told apart`() {
        val message = "Input token ids are too long. Exceeding the maximum number of tokens allowed: 914 >= 512"
        assertTrue(TooLong.isMeantBy(message))
        assertFalse(TooLong.isMeantBy("Status Code: 8. Message: out of memory"))
        assertFalse(TooLong.isMeantBy(null))
    }
}
