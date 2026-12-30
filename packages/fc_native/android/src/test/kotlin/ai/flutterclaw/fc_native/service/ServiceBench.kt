package ai.flutterclaw.fc_native.service

import ai.flutterclaw.fc_native.NativeServiceNotice
import ai.flutterclaw.fc_native.NativeTint
import ai.flutterclaw.fc_native.PhoneTest
import android.app.Notification
import android.app.NotificationManager
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.DelicateCoroutinesApi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.GlobalScope
import kotlinx.coroutines.async
import org.robolectric.Robolectric.buildService
import org.robolectric.Shadows.shadowOf

/** Starts the service as Android does. */
@OptIn(DelicateCoroutinesApi::class, ExperimentalCoroutinesApi::class)
abstract class ServiceBench : PhoneTest() {
    internal val words = NativeServiceNotice(
        title = "Lola is here for you",
        text = "Just ask, any time.",
        usesMicrophone = false,
        isLasting = true,
        askLabel = "Ask",
        talkLabel = "Talk",
        agentId = "phone/lola",
        orbColors = listOf(0xFFFF9DAF, 0xFFF4514C, 0xFFF28C00),
        tint = NativeTint(0xFFC52C2A, 0xFFFD8378),
    )
    internal val planned = words.copy(text = "Next: 7:30 · Morning briefing", publicText = words.text)

    /** While it runs for work or a conversation only. */
    internal val busy = words.copy(
        title = "An agent is still working",
        text = "This goes away when the work is done.",
        isLasting = false,
        stopLabel = "Stop",
        askLabel = null,
        talkLabel = null,
        orbColors = emptyList(),
        tint = null,
    )

    /** Robolectric only writes down that a service was asked for. */
    internal fun start(notice: NativeServiceNotice = words): FcService {
        val asked = GlobalScope.async(Dispatchers.Unconfined, CoroutineStart.UNDISPATCHED) {
            native.service.start(notice)
        }
        val intent = assertNotNull(shadow.nextStartedService)
        val service = buildService(FcService::class.java, intent).create().startCommand(0, 1).get()
        settle()
        asked.getCompletionExceptionOrNull()?.let { throw it }
        assertTrue(asked.isCompleted)
        return service
    }

    internal val FcService.shown: Notification? get() = shadowOf(this).lastForegroundNotification
    internal val manager get() = application.getSystemService(NotificationManager::class.java)
}
