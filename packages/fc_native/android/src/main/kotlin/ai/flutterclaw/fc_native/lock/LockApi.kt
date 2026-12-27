package ai.flutterclaw.fc_native.lock

import ai.flutterclaw.fc_native.LockHostApi
import ai.flutterclaw.fc_native.NativeCover

/** The contract of the door of the app. */
internal class LockApi(
    private val owner: Owner,
    private val absences: Absences,
    private val cover: WindowCover,
) : LockHostApi {
    override fun kind() = owner.kind()

    override suspend fun unlock(title: String, reason: String) = owner.unlock(title, reason)

    override fun absence() = absences.last

    override fun setCover(cover: NativeCover?) = this.cover.set(cover)

    override fun reveal() = cover.reveal()
}
