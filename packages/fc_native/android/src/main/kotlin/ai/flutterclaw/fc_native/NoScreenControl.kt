package ai.flutterclaw.fc_native

import ai.flutterclaw.fc_native.core.Failures
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow

/** For the build that must not operate other apps. See [ScreenProvider]. */
internal object NoScreenControl : ScreenHostApi {
    override fun events(): Flow<ScreenEvent> = flow { awaitCancellation() }

    override fun access() = ScreenAccess.UNSUPPORTED

    override fun openAccessSettings() = refuse()

    override suspend fun snapshot(maxElements: Long) = refuse()

    override suspend fun screenshot(maxSide: Long, quality: Long) = refuse()

    override suspend fun tapElement(id: Long, expectedPackage: String) = refuse()

    override suspend fun tap(x: Long, y: Long, holdMillis: Long, expectedPackage: String) = refuse()

    override suspend fun swipe(
        fromX: Long,
        fromY: Long,
        toX: Long,
        toY: Long,
        millis: Long,
        expectedPackage: String,
    ) = refuse()

    override suspend fun setText(id: Long, text: String, expectedPackage: String) = refuse()

    override suspend fun press(key: ScreenKey, expectedPackage: String?) = refuse()

    override suspend fun openApp(packageName: String) = refuse()

    override suspend fun apps() = refuse()

    override suspend fun showControlBar(agentName: String, step: String, labels: ScreenBarLabels) = refuse()

    override fun updateControlBar(step: String) = Unit

    override fun hideControlBar() = Unit

    override suspend fun awaitTurn() = refuse()

    override fun waitForUser(isWaiting: Boolean) = Unit

    override suspend fun showQuestion(question: ScreenQuestion) = refuse()

    override fun hideQuestion(id: String) = Unit

    private fun refuse(): Nothing = throw Failures.unsupported("This build cannot operate other apps")
}
