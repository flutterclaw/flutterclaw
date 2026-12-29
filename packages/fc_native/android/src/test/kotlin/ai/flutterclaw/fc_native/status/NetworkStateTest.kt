package ai.flutterclaw.fc_native.status

import ai.flutterclaw.fc_native.PhoneTest
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.NetworkCapabilities
import android.net.NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL
import android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET
import android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED
import kotlin.test.assertEquals
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowConnectivityManager
import org.robolectric.shadows.ShadowNetworkCapabilities

/** Android 11 now and then believes that a call of the app comes from another one. */
@Implements(ConnectivityManager::class)
class ConfusedNetworks : ShadowConnectivityManager() {
    @Implementation
    override fun registerDefaultNetworkCallback(callback: NetworkCallback): Unit =
        throw SecurityException("Package android does not belong to 10123")
}

@Config(sdk = [30], shadows = [ConfusedNetworks::class])
class NetworkStateTest : PhoneTest() {
    @Test
    fun `a network that cannot be watched does not take the other news along`() {
        val networks = shadowOf(application.getSystemService(ConnectivityManager::class.java))
        val events = listen(native.events.events)
        assertEquals(1, networks.networkCallbacks.size)
        events.job.cancel()
        settle()
        assertEquals(0, networks.networkCallbacks.size)
    }

    /** Networks in China, of companies and with a blocker of ads are never validated. */
    @Test
    fun `a network that Google cannot see is tried all the same`() {
        val unseen = read(NET_CAPABILITY_INTERNET)
        assertEquals(true, unseen.isOnline)
        assertEquals(false, unseen.isProven)
        val seen = read(NET_CAPABILITY_INTERNET, NET_CAPABILITY_VALIDATED)
        assertEquals(true, seen.isOnline)
        assertEquals(true, seen.isProven)
        assertEquals(false, read(NET_CAPABILITY_INTERNET, NET_CAPABILITY_CAPTIVE_PORTAL).isOnline)
        assertEquals(false, read().isOnline)
    }

    private fun read(vararg known: Int): NetworkState.Snapshot {
        val connectivity = application.getSystemService(ConnectivityManager::class.java)
        val capabilities: NetworkCapabilities = ShadowNetworkCapabilities.newInstance()
        listOf(NET_CAPABILITY_INTERNET, NET_CAPABILITY_VALIDATED, NET_CAPABILITY_CAPTIVE_PORTAL)
            .forEach { shadowOf(capabilities).removeCapability(it) }
        known.forEach { shadowOf(capabilities).addCapability(it) }
        shadowOf(connectivity).setNetworkCapabilities(connectivity.activeNetwork, capabilities)
        return NetworkState(application).read()
    }
}
