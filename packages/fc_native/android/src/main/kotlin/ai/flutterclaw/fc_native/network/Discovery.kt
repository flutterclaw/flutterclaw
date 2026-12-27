package ai.flutterclaw.fc_native.network

import ai.flutterclaw.fc_native.DiscoveryDenied
import ai.flutterclaw.fc_native.NativePeer
import ai.flutterclaw.fc_native.PeerFound
import ai.flutterclaw.fc_native.PeerLost
import ai.flutterclaw.fc_native.SystemEvent
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.core.Failures
import android.content.Context
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.net.nsd.NsdManager
import android.net.nsd.NsdManager.DiscoveryListener
import android.net.nsd.NsdManager.RegistrationListener
import android.net.nsd.NsdManager.ResolveListener
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.Handler
import android.util.Log
import androidx.core.content.ContextCompat
import java.net.Inet4Address
import java.net.InetAddress

/** Finds other machines on the local network and lets them find us. Main thread only. */
internal class Discovery(
    private val context: Context,
    private val main: Handler,
    private val events: EventOutbox<SystemEvent>,
) {
    private val nsd by lazy { context.getSystemService(NsdManager::class.java) }
    private val searches = HashMap<String, Search>()
    private var announcement: RegistrationListener? = null

    /** Android resolves one name at a time and refuses a second request, so they wait here. */
    private val names = ArrayDeque<Pair<Search, NsdServiceInfo>>()
    private var resolving: Resolution? = null

    fun start(type: String) {
        if (type in searches) return
        if (isNetworkForbidden()) {
            events.send(DiscoveryDenied(type))
            return
        }
        val search = Search(type)
        searches[type] = search
        nsd.discoverServices(type, NsdManager.PROTOCOL_DNS_SD, search)
    }

    fun stop(type: String) {
        val search = searches.remove(type) ?: return
        names.removeAll { it.first === search }
        search.stop()
    }

    /** Apps that target Android 17 need a permission for the local network, and requests just time out. */
    private fun isNetworkForbidden() = Build.VERSION.SDK_INT >= 37 &&
        context.applicationInfo.targetSdkVersion >= 37 &&
        ContextCompat.checkSelfPermission(context, LOCAL_NETWORK) != PERMISSION_GRANTED

    fun announce(type: String, name: String, port: Int, txt: Map<String, String>) {
        if (port !in 1..65535) throw Failures.failed("$port is not a port")
        stopAnnouncing()
        val info = NsdServiceInfo().apply {
            serviceName = name
            serviceType = type
            this.port = port
            txt.forEach { (key, value) -> setAttribute(key, value) }
        }
        val listener = Registration()
        announcement = listener
        nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener)
    }

    fun stopAnnouncing() {
        announcement?.let(nsd::unregisterService)
        announcement = null
    }

    private inner class Search(val type: String) : DiscoveryListener {
        /** Android refuses to stop a search that did not start yet. */
        private var isStarted = false
        private var isStopped = false

        fun stop() {
            isStopped = true
            if (isStarted) nsd.stopServiceDiscovery(this)
        }

        override fun onDiscoveryStarted(serviceType: String) = onMain {
            isStarted = true
            if (isStopped) nsd.stopServiceDiscovery(this)
        }

        override fun onServiceFound(info: NsdServiceInfo) = onMain {
            if (isStopped) return@onMain
            names.addLast(this to info)
            resolveNext()
        }

        override fun onServiceLost(info: NsdServiceInfo) = onMain {
            if (!isStopped) events.send(PeerLost(info.serviceName, type))
        }

        override fun onStartDiscoveryFailed(serviceType: String, code: Int) = onMain {
            Log.w(TAG, "Cannot look for $type: error $code")
            searches.remove(type, this)
            if (code == PERMISSION_DENIED) events.send(DiscoveryDenied(type))
        }

        override fun onDiscoveryStopped(serviceType: String) = Unit

        override fun onStopDiscoveryFailed(serviceType: String, code: Int) {
            Log.w(TAG, "Cannot stop looking for $type: error $code")
        }
    }

    private fun resolveNext() {
        if (resolving != null) return
        val (search, info) = names.removeFirstOrNull() ?: return
        val resolution = Resolution(search)
        resolving = resolution
        main.postDelayed(resolution.timeout, RESOLVE_MILLIS)
        // Its successor stays registered and would keep the radio busy.
        @Suppress("DEPRECATION")
        nsd.resolveService(info, resolution)
    }

    private inner class Resolution(private val search: Search) : ResolveListener {
        /** Android answers late or never when the other machine just left. */
        val timeout = Runnable { finish() }

        override fun onServiceResolved(info: NsdServiceInfo) = onMain {
            val host = addresses(info).minByOrNull { it !is Inet4Address }?.hostAddress
            if (host != null && searches[search.type] === search) {
                val txt = info.attributes.mapValues { (_, value) -> value?.toString(Charsets.UTF_8).orEmpty() }
                events.send(
                    PeerFound(NativePeer(info.serviceName, search.type, host, info.port.toLong(), txt)),
                )
            }
            finish()
        }

        override fun onResolveFailed(info: NsdServiceInfo, code: Int) = onMain {
            Log.i(TAG, "Cannot find the address of a peer: error $code")
            finish()
        }

        private fun finish() {
            if (resolving !== this) return
            main.removeCallbacks(timeout)
            resolving = null
            resolveNext()
        }

        private fun addresses(info: NsdServiceInfo): List<InetAddress> {
            if (Build.VERSION.SDK_INT >= 34) return info.hostAddresses
            @Suppress("DEPRECATION")
            return listOfNotNull(info.host)
        }
    }

    private class Registration : RegistrationListener {
        override fun onServiceRegistered(info: NsdServiceInfo) = Unit

        override fun onServiceUnregistered(info: NsdServiceInfo) = Unit

        override fun onRegistrationFailed(info: NsdServiceInfo, code: Int) {
            Log.w(TAG, "Cannot announce the gateway: error $code")
        }

        override fun onUnregistrationFailed(info: NsdServiceInfo, code: Int) {
            Log.w(TAG, "Cannot stop announcing the gateway: error $code")
        }
    }

    private fun onMain(action: () -> Unit) {
        main.post(action)
    }

    private companion object {
        const val TAG = "Discovery"
        const val RESOLVE_MILLIS = 10_000L

        /** `NsdManager.FAILURE_PERMISSION_DENIED`, new in Android 17. */
        const val PERMISSION_DENIED = 7
        const val LOCAL_NETWORK = "android.permission.ACCESS_LOCAL_NETWORK"
    }
}
