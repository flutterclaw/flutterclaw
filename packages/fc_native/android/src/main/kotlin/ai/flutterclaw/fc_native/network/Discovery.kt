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
import android.content.res.Configuration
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

    /** Android resolves one name at a time for a client and refuses a second request, so they wait here. */
    private val names = ArrayDeque<Pair<Search, NsdServiceInfo>>()
    private val resolutions = ArrayList<Resolution>()

    /**
     * Before Android 14 nobody can stop a resolution. The one of a machine that is gone keeps its
     * client busy, perhaps for ever, so the next name then needs another client.
     */
    private val idleClients by lazy { arrayListOf(nsd) }

    fun start(type: String) {
        if (type in searches) return
        if (isNetworkForbidden()) {
            events.send(DiscoveryDenied(type))
            return
        }
        val search = Search(type)
        nsd.discoverServices(type, NsdManager.PROTOCOL_DNS_SD, search)
        searches[type] = search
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
        nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener)
        announcement = listener
    }

    fun stopAnnouncing() {
        val listener = announcement ?: return
        announcement = null
        quietly { nsd.unregisterService(listener) }
    }

    /** Android forgets a listener after an error and then refuses to end what it did. */
    private inline fun quietly(end: () -> Unit) = try {
        end()
    } catch (error: IllegalArgumentException) {
        Log.i(TAG, "It was over already: ${error.message}")
        Unit
    }

    private inner class Search(val type: String) : DiscoveryListener {
        /** Android refuses to stop a search that did not start yet. */
        private var isStarted = false
        private var isStopped = false

        fun stop() {
            isStopped = true
            if (isStarted) quietly { nsd.stopServiceDiscovery(this) }
        }

        override fun onDiscoveryStarted(serviceType: String) = onMain {
            isStarted = true
            if (isStopped) quietly { nsd.stopServiceDiscovery(this) }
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
        if (resolutions.any { !it.isLate }) return
        // A late answer still counts, and a second request for it would take one more client.
        names.removeAll { (search, info) -> resolutions.any { it.isFor(search.type, info.serviceName) } }
        if (names.isEmpty()) return
        val client = idleClients.removeLastOrNull() ?: if (resolutions.size < MOST_CLIENTS) newClient() else return
        val (search, info) = names.removeFirst()
        val resolution = Resolution(search.type, info.serviceName, client)
        resolutions += resolution
        main.postDelayed(resolution.timeout, RESOLVE_MILLIS)
        // Its successor stays registered and would keep the radio busy.
        try {
            @Suppress("DEPRECATION")
            client.resolveService(info, resolution)
        } catch (error: RuntimeException) {
            // A name that some other machine made up.
            Log.w(TAG, "Android does not look up a peer", error)
            resolution.finish()
        }
    }

    /** A context hands out the same manager every time, a new context has a new one. */
    private fun newClient(): NsdManager =
        context.createConfigurationContext(Configuration()).getSystemService(NsdManager::class.java)

    private inner class Resolution(
        private val type: String,
        private val name: String,
        private val client: NsdManager,
    ) : ResolveListener {
        /** The others no longer wait for it. */
        var isLate = false
            private set

        /** Android answers late or never when the other machine just left. */
        val timeout = Runnable {
            if (Build.VERSION.SDK_INT >= 34) {
                // Otherwise it goes on looking.
                quietly { client.stopServiceResolution(this) }
                finish()
            } else {
                isLate = true
                resolveNext()
            }
        }

        fun isFor(type: String, name: String) = type == this.type && name == this.name

        override fun onServiceResolved(info: NsdServiceInfo) = onMain {
            val host = addresses(info).minByOrNull { it !is Inet4Address }?.hostAddress
            if (host != null && type in searches) {
                val txt = info.attributes.mapValues { (_, value) -> value?.toString(Charsets.UTF_8).orEmpty() }
                events.send(
                    PeerFound(NativePeer(info.serviceName, type, host, info.port.toLong(), txt)),
                )
            }
            finish()
        }

        override fun onResolveFailed(info: NsdServiceInfo, code: Int) = onMain {
            Log.i(TAG, "Cannot find the address of a peer: error $code")
            finish()
        }

        fun finish() {
            if (!resolutions.remove(this)) return
            main.removeCallbacks(timeout)
            idleClients += client
            resolveNext()
        }

        private fun addresses(info: NsdServiceInfo): List<InetAddress> {
            if (Build.VERSION.SDK_INT >= 34) return info.hostAddresses
            @Suppress("DEPRECATION")
            return listOfNotNull(info.host)
        }
    }

    private inner class Registration : RegistrationListener {
        override fun onServiceRegistered(info: NsdServiceInfo) = Unit

        override fun onServiceUnregistered(info: NsdServiceInfo) = Unit

        override fun onRegistrationFailed(info: NsdServiceInfo, code: Int) = onMain {
            Log.w(TAG, "Cannot announce the gateway: error $code")
            if (announcement === this) announcement = null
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

        /** Each has a thread. So many machines that are gone at once are somebody's joke. */
        const val MOST_CLIENTS = 8

        /** `NsdManager.FAILURE_PERMISSION_DENIED`, new in Android 17. */
        const val PERMISSION_DENIED = 7
        const val LOCAL_NETWORK = "android.permission.ACCESS_LOCAL_NETWORK"
    }
}
