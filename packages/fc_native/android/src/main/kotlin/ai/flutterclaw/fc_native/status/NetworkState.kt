package ai.flutterclaw.fc_native.status

import ai.flutterclaw.fc_native.NativeTransport
import android.content.Context
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL
import android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET
import android.net.NetworkCapabilities.NET_CAPABILITY_NOT_METERED
import android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED
import android.net.NetworkCapabilities.TRANSPORT_CELLULAR
import android.net.NetworkCapabilities.TRANSPORT_ETHERNET
import android.net.NetworkCapabilities.TRANSPORT_VPN
import android.net.NetworkCapabilities.TRANSPORT_WIFI
import android.net.NetworkRequest
import android.util.Log
import java.net.Inet4Address
import java.net.InetAddress

/** The networks of the phone. Reading works at any time; callbacks run only when asked for. */
internal class NetworkState(context: Context) {
    data class Snapshot(
        val transport: NativeTransport,
        val isOnline: Boolean,
        val isProven: Boolean,
        val isMetered: Boolean,
        val isConstrained: Boolean,
        val hasVpn: Boolean,
        val localAddresses: List<String>,
    )

    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private var callbacks: List<NetworkCallback> = emptyList()

    /** Servers of the network in use. A VPN brings its own. */
    val dnsServers: List<String>
        get() = connectivity.getLinkProperties(connectivity.activeNetwork)
            ?.dnsServers.orEmpty().mapNotNull { it.hostAddress }

    fun read(): Snapshot {
        val network = connectivity.activeNetwork
        val capabilities = connectivity.getNetworkCapabilities(network)
        return Snapshot(
            transport = transport(capabilities),
            isOnline = capabilities != null && leadsOut(capabilities),
            isProven = capabilities?.hasCapability(NET_CAPABILITY_VALIDATED) == true,
            isMetered = capabilities != null && !capabilities.hasCapability(NET_CAPABILITY_NOT_METERED),
            isConstrained = connectivity.restrictBackgroundStatus ==
                ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED,
            hasVpn = capabilities?.hasTransport(TRANSPORT_VPN) == true,
            localAddresses = localAddresses(),
        )
    }

    /**
     * Whether it is worth trying. That Android has validated a network says no more: it asks a
     * server of Google for that, which whole countries, companies and blockers of ads do not let
     * through, and everything else works there.
     */
    private fun leadsOut(capabilities: NetworkCapabilities) =
        capabilities.hasCapability(NET_CAPABILITY_INTERNET) &&
            !capabilities.hasCapability(NET_CAPABILITY_CAPTIVE_PORTAL)

    /** A VPN names the network below it next to itself. */
    private fun transport(capabilities: NetworkCapabilities?) = when {
        capabilities == null -> NativeTransport.NONE
        capabilities.hasTransport(TRANSPORT_WIFI) -> NativeTransport.WIFI
        capabilities.hasTransport(TRANSPORT_ETHERNET) -> NativeTransport.ETHERNET
        capabilities.hasTransport(TRANSPORT_CELLULAR) -> NativeTransport.CELLULAR
        else -> NativeTransport.OTHER
    }

    private fun localAddresses(): List<String> {
        // Deprecated in favor of callbacks, which would have to run all the time for this.
        @Suppress("DEPRECATION")
        val networks: Array<Network> = connectivity.allNetworks
        return networks
            .filter { isLocal(connectivity.getNetworkCapabilities(it)) }
            .flatMap { connectivity.getLinkProperties(it).addresses() }
            .distinct()
            .sortedBy { it !is Inet4Address }
            .mapNotNull { it.hostAddress }
    }

    /** A VPN counts also above mobile data, because only its members can use its addresses. */
    private fun isLocal(capabilities: NetworkCapabilities?): Boolean = capabilities != null &&
        LOCAL_TRANSPORTS.any(capabilities::hasTransport)

    private fun LinkProperties?.addresses(): List<InetAddress> = this?.linkAddresses.orEmpty()
        .map { it.address }
        .filterNot { it.isLinkLocalAddress || it.isLoopbackAddress }

    /** [onChange] is called on a thread of the system, often several times for one change. */
    fun listen(onChange: () -> Unit) {
        stop()
        fun callback() = object : NetworkCallback() {
            override fun onAvailable(network: Network) = onChange()

            override fun onLost(network: Network) = onChange()

            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) = onChange()

            override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) = onChange()
        }
        val request = NetworkRequest.Builder().removeCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN).build()
        callbacks = listOfNotNull(
            registered(callback()) { connectivity.registerDefaultNetworkCallback(it) },
            registered(callback()) { connectivity.registerNetworkCallback(request, it) },
        )
    }

    /**
     * Android 11 sometimes takes the app for another one and refuses. What else is watched goes on,
     * and whoever reads still gets the truth.
     */
    private fun registered(callback: NetworkCallback, register: (NetworkCallback) -> Unit) = try {
        register(callback)
        callback
    } catch (error: SecurityException) {
        Log.w("fc_native", "A network is not watched: ${error.javaClass.simpleName}")
        null
    }

    fun stop() {
        callbacks.forEach(connectivity::unregisterNetworkCallback)
        callbacks = emptyList()
    }

    private companion object {
        val LOCAL_TRANSPORTS = listOf(TRANSPORT_WIFI, TRANSPORT_ETHERNET, TRANSPORT_VPN)
    }
}
