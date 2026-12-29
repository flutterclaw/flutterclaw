package ai.flutterclaw.fc_native.status

import ai.flutterclaw.fc_native.PhoneTest
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import kotlin.test.assertEquals
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowConnectivityManager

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
}
