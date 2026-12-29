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

    override fun allowApps(packageNames: List<String>) = Unit

    override suspend fun snapshot(maxElements: Long, isSettled: Boolean) = refuse()

    override suspend fun awaitChange(mostMillis: Long) = refuse()

    override suspend fun screenshot(maxSide: Long, quality: Long, marks: List<ScreenMark>) = refuse()

    override suspend fun tapElement(id: Long, isLong: Boolean, expectedPackage: String) = refuse()

    override suspend fun touch(fingers: List<ScreenFinger>, expectedPackage: String) = refuse()

    override suspend fun setText(id: Long, text: String, isAdded: Boolean, expectedPackage: String) = refuse()

    override suspend fun scroll(id: Long?, direction: ScreenDirection, expectedPackage: String) = refuse()

    override suspend fun press(key: ScreenKey, expectedPackage: String?) = refuse()

    override suspend fun openLink(packageName: String, link: String) = refuse()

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
