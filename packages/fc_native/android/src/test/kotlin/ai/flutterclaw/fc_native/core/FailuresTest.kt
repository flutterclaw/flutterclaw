package ai.flutterclaw.fc_native.core

import ai.flutterclaw.fc_native.NativeError
import android.content.ActivityNotFoundException
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import org.junit.Test

class FailuresTest {
    @Test
    fun `what no app opens is missing on this phone, and has not failed`() {
        val error = assertFailsWith<NativeError> { reporting { throw ActivityNotFoundException("No Activity") } }
        assertEquals("unsupported", error.code)
    }
}
