package ai.flutterclaw.fc_native.network

import ai.flutterclaw.fc_native.PeerFound
import ai.flutterclaw.fc_native.PhoneTest
import android.net.InetAddresses
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import java.time.Duration
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowNsdManager

/** The shadow of Robolectric knows how to resolve a name, but not how to stop it. */
@Implements(NsdManager::class)
class StoppableNsdManager : ShadowNsdManager() {
    @Implementation(minSdk = 34)
    fun stopServiceResolution(listener: NsdManager.ResolveListener) = removeResolveListener(listener)
}

@Config(shadows = [StoppableNsdManager::class])
class DiscoveryTest : PhoneTest() {
    private val shadowNsd: ShadowNsdManager = shadowOf(application.getSystemService(NsdManager::class.java))
    private val type = "_hermes._tcp"

    private fun peer(name: String) = NsdServiceInfo().apply {
        serviceName = name
        serviceType = type
    }

    private fun announced(name: String) = shadowNsd.getRegistrationListener(peer(name))

    @Test
    fun `after an announcement that failed the next one works`() {
        native.discovery.announce(type, "phone", 9120, emptyMap())
        val listener = announced("phone")!!
        // Android has forgotten the listener by then, and refuses to end what it did.
        application.getSystemService(NsdManager::class.java).unregisterService(listener)
        listener.onRegistrationFailed(peer("phone"), NsdManager.FAILURE_INTERNAL_ERROR)
        settle()
        native.discovery.announce(type, "phone 2", 9120, emptyMap())
        assertTrue(announced("phone 2") != null)
        native.discovery.stopAnnouncing()
    }

    @Test
    fun `a peer that does not answer does not keep the others waiting`() {
        val events = listen(native.events.events)
        native.discovery.start(type)
        val search = shadowNsd.getDiscoveryListeners(type).orEmpty().single()
        search.onDiscoveryStarted(type)
        search.onServiceFound(peer("gone"))
        search.onServiceFound(peer("here"))
        settle()
        assertEquals(1, shadowNsd.getResolveListeners(peer("gone")).orEmpty().size)
        assertEquals(0, shadowNsd.getResolveListeners(peer("here")).orEmpty().size)
        pass(Duration.ofSeconds(11))
        // Nor does Android go on looking for it.
        assertEquals(0, shadowNsd.getResolveListeners(peer("gone")).orEmpty().size)
        shadowNsd.getResolveListeners(peer("here")).orEmpty().single().onServiceResolved(
            peer("here").apply {
                port = 9120
                hostAddresses = listOf(InetAddresses.parseNumericAddress("192.0.2.7"))
            },
        )
        settle()
        assertEquals(listOf("192.0.2.7"), events.heard.filterIsInstance<PeerFound>().map { it.peer.host })
    }
}
