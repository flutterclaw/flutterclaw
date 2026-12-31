package ai.flutterclaw.fc_native.builtin

import ai.flutterclaw.fc_native.BuiltInAnswered
import ai.flutterclaw.fc_native.BuiltInDownloading
import ai.flutterclaw.fc_native.BuiltInEvent
import ai.flutterclaw.fc_native.BuiltInFailed
import ai.flutterclaw.fc_native.BuiltInFailure
import ai.flutterclaw.fc_native.BuiltInReadiness
import ai.flutterclaw.fc_native.BuiltInRequest
import ai.flutterclaw.fc_native.BuiltInStatus
import ai.flutterclaw.fc_native.BuiltInText
import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.OpenModelAbility
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.openmodels.OpenModels
import com.google.mlkit.genai.common.GenAiException
import com.google.mlkit.genai.common.GenAiException.ErrorCode
import java.time.Duration
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertIs
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Test

class BuiltInTest : PhoneTest() {
    private class Model : BuiltInModel {
        var state: () -> BuiltInStatus = { BuiltInStatus(BuiltInReadiness.READY, 4000, true) }
        var says: (BuiltInRequest) -> Flow<BuiltInEvent> = {
            flowOf(BuiltInText(it.id, "Hi"), BuiltInAnswered(it.id, emptyList(), false, 3, 1))
        }
        var loads: Flow<Double?> = flowOf(null, 0.5, 1.0)

        override suspend fun status() = state()

        override fun answer(request: BuiltInRequest) = says(request)

        override fun download() = loads
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val model = Model()
    private val openModels = OpenModels(scope, OpenModelAbility(false, 0)) { error("Nothing here runs it") }
    private val builtIn = BuiltIn(scope, openModels) { model }
    private val heard = mutableListOf<BuiltInEvent>()

    private fun listen() = scope.launch { builtIn.events().collect { heard += it } }

    private fun question(id: String) = BuiltInRequest(id, "", emptyList(), emptyList())

    @After
    fun end() = scope.cancel()

    @Test
    fun `an answer comes in pieces and ends`() {
        // The first piece can be there before anybody listens.
        builtIn.answer(question("a"))
        listen()
        assertEquals(listOf(BuiltInText("a", "Hi"), BuiltInAnswered("a", emptyList(), false, 3, 1)), heard)
    }

    @Test
    fun `a failure keeps its reason and how long to wait`() {
        listen()
        model.says = { flow { throw GenAiException(null, ErrorCode.BUSY, Duration.ofSeconds(2)) } }
        builtIn.answer(question("a"))
        val failed = assertIs<BuiltInFailed>(heard.single())
        assertEquals(BuiltInFailure.BUSY, failed.failure)
        assertEquals(2000, failed.retryAfterMs)
        model.says = { flow { throw IllegalStateException("broken") } }
        builtIn.answer(question("b"))
        assertEquals(BuiltInFailure.FAILED, assertIs<BuiltInFailed>(heard.last()).failure)
        model.says = { flowOf() }
        builtIn.answer(question("c"))
        assertEquals("c", assertIs<BuiltInFailed>(heard.last()).id)
    }

    @Test
    fun `the reasons of the system are told apart`() {
        fun of(code: Int) = NanoFailures.of("a", GenAiException(null, code)).failure
        assertEquals(BuiltInFailure.TOO_LONG, of(ErrorCode.REQUEST_TOO_LARGE))
        assertEquals(BuiltInFailure.REFUSED, of(ErrorCode.RESPONSE_PROCESSING_ERROR))
        assertEquals(BuiltInFailure.QUOTA, of(ErrorCode.PER_APP_BATTERY_USE_QUOTA_EXCEEDED))
        assertEquals(BuiltInFailure.BACKGROUND, of(ErrorCode.BACKGROUND_USE_BLOCKED))
        assertEquals(BuiltInFailure.UNAVAILABLE, of(ErrorCode.NOT_AVAILABLE))
        assertEquals(BuiltInFailure.FAILED, of(ErrorCode.UNKNOWN))
    }

    @Test
    fun `nobody hears of an answer that was called off`() {
        listen()
        val stopped = CompletableDeferred<Unit>()
        model.says = {
            flow {
                try {
                    awaitCancellation()
                } finally {
                    stopped.complete(Unit)
                }
            }
        }
        builtIn.answer(question("a"))
        builtIn.cancel("a")
        assertTrue(stopped.isCompleted)
        assertTrue(heard.isEmpty())
    }

    @Test
    fun `a phone without the service has no model`() = runBlocking {
        model.state = { throw GenAiException(null, ErrorCode.AICORE_INCOMPATIBLE) }
        assertEquals(BuiltInReadiness.NONE, builtIn.status().readiness)
    }

    @Test
    fun `a download tells how far it is`() = runBlocking {
        listen()
        builtIn.download()
        assertEquals(listOf<BuiltInEvent>(BuiltInDownloading(null), BuiltInDownloading(0.5), BuiltInDownloading(1.0)), heard)
        model.loads = flow { throw GenAiException(null, ErrorCode.NOT_ENOUGH_DISK_SPACE) }
        assertEquals("noSpace", assertFailsWith<NativeError> { builtIn.download() }.code)
    }
}
