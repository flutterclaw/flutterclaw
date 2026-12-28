package ai.flutterclaw.fc_native.network

import ai.flutterclaw.fc_native.PeerFound
import ai.flutterclaw.fc_native.PhoneTest
import android.net.InetAddresses
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import java.net.InetAddress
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

/**
 * Before Android 14: a manager resolves one name and refuses the next until the first one has an
 * answer, which never comes from a machine that is gone, and which nobody can give up.
 */
@Implements(NsdManager::class)
class StubbornNsdManager : ShadowNsdManager() {
    private var busyWith: String? = null

    @Implementation
    override fun resolveService(info: NsdServiceInfo, listener: NsdManager.ResolveListener) {
        if (busyWith != null) return listener.onResolveFailed(info, NsdManager.FAILURE_ALREADY_ACTIVE)
        busyWith = info.serviceName
        asked += info.serviceName
        answers[info.serviceName] = { address ->
            busyWith = null
            info.port = 9120
            info.host = InetAddress.getByName(address)
            listener.onServiceResolved(info)
        }
    }

    companion object {
        val asked = mutableListOf<String>()
        val answers = mutableMapOf<String, (String) -> Unit>()
    }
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

    /** A search on a phone before Android 14, and the hosts that Dart heard of. */
    private fun searchOnOldPhone(): Pair<NsdManager.DiscoveryListener, () -> List<String>> {
        StubbornNsdManager.asked.clear()
        StubbornNsdManager.answers.clear()
        val events = listen(native.events.events)
        return search() to { events.heard.filterIsInstance<PeerFound>().map { it.peer.host } }
    }

    private fun search(): NsdManager.DiscoveryListener {
        native.discovery.start(type)
        val search = shadowNsd.getDiscoveryListeners(type).orEmpty().last()
        search.onDiscoveryStarted(type)
        return search
    }

    private fun answer(name: String, address: String) {
        StubbornNsdManager.answers.getValue(name)(address)
        settle()
    }

    @Test
    @Config(sdk = [26, 28, 31, 33], shadows = [StubbornNsdManager::class])
    fun `before Android 14 machines that are gone do not hide the others`() {
        val (search, hosts) = searchOnOldPhone()
        listOf("gone", "gone too", "here", "there").forEach { search.onServiceFound(peer(it)) }
        settle()
        assertEquals(listOf("gone"), StubbornNsdManager.asked)
        pass(Duration.ofSeconds(21))
        answer("here", "192.0.2.7")
        answer("there", "192.0.2.8")
        assertEquals(listOf("192.0.2.7", "192.0.2.8"), hosts())
        // One of them was only slow.
        answer("gone", "192.0.2.9")
        assertEquals("192.0.2.9", hosts().last())
    }

    @Test
    @Config(sdk = [33], shadows = [StubbornNsdManager::class])
    fun `a machine that is gone takes one place, however often somebody looks`() {
        val (_, hosts) = searchOnOldPhone()
        native.discovery.stop(type)
        repeat(20) {
            val search = search()
            search.onServiceFound(peer("gone"))
            pass(Duration.ofSeconds(11))
            native.discovery.stop(type)
            search.onDiscoveryStopped(type)
        }
        assertEquals(listOf("gone"), StubbornNsdManager.asked)
        search().onServiceFound(peer("here"))
        settle()
        answer("here", "192.0.2.7")
        // It came back while somebody looks again.
        answer("gone", "192.0.2.9")
        assertEquals(listOf("192.0.2.7", "192.0.2.9"), hosts())
    }

    @Test
    @Config(sdk = [33], shadows = [StubbornNsdManager::class])
    fun `when too many are gone, the others wait for a place and get it`() {
        val (search, hosts) = searchOnOldPhone()
        repeat(9) { search.onServiceFound(peer("gone $it")) }
        search.onServiceFound(peer("here"))
        pass(Duration.ofMinutes(5))
        assertEquals(8, StubbornNsdManager.asked.size)
        answer("gone 0", "192.0.2.1")
        pass(Duration.ofSeconds(11))
        answer("gone 1", "192.0.2.2")
        answer("here", "192.0.2.7")
        assertEquals("192.0.2.7", hosts().last())
    }
}
