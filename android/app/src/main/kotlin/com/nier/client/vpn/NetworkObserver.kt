package com.nier.client.vpn

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import com.nier.client.core.CoreManager
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.util.concurrent.ConcurrentHashMap

/**
 * 监听 Android 底层网络变化，并在 Wi-Fi/移动数据切换时更新内核 DNS、
 * 关闭旧网络上的连接池。参考 FlClash 的 NetworkObserver 实现。
 */
class NetworkObserver(private val context: Context) {
    companion object {
        private const val TAG = "NierNetwork"
        private const val DNS_PORT = 53
        private const val DNS_UPDATE_DELAY_MILLIS = 200L
    }

    private data class NetworkInfo(
        @Volatile var losingUntilMillis: Long = 0,
        @Volatile var dnsList: List<InetAddress> = emptyList(),
    ) {
        val priorityPenalty: Int
            get() = if (losingUntilMillis > System.currentTimeMillis()) 10 else 0
    }

    private val connectivityManager =
        context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
    private val handlerThread = HandlerThread("NierNetworkObserver").apply { start() }
    private val handler = Handler(handlerThread.looper)
    private val networkInfos = ConcurrentHashMap<Network, NetworkInfo>()
    private var currentDnsList: List<String> = emptyList()
    private var currentNetwork: Network? = null
    private var started = false

    private val request = NetworkRequest.Builder().apply {
        addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
        addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            addCapability(NetworkCapabilities.NET_CAPABILITY_FOREGROUND)
        }
    }.build()

    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            networkInfos[network] = NetworkInfo()
            scheduleUpdate()
        }

        override fun onLosing(network: Network, maxMsToLive: Int) {
            val info = networkInfos[network] ?: return
            info.losingUntilMillis = System.currentTimeMillis() + maxMsToLive
            scheduleUpdate()
            if (maxMsToLive > 0) {
                handler.postDelayed({
                    if (networkInfos.containsKey(network)) updateDns()
                }, maxMsToLive.toLong() + 50)
            }
        }

        override fun onLost(network: Network) {
            networkInfos.remove(network)
            scheduleUpdate()
        }

        override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
            networkInfos[network]?.dnsList = linkProperties.dnsServers
            scheduleUpdate()
        }
    }

    private val updateTask = Runnable { updateDns() }

    private fun scheduleUpdate() {
        handler.removeCallbacks(updateTask)
        handler.postDelayed(updateTask, DNS_UPDATE_DELAY_MILLIS)
    }

    @Synchronized
    fun start() {
        if (started) return
        val manager = connectivityManager
        if (manager == null) {
            Log.w(TAG, "ConnectivityManager unavailable")
            return
        }
        runCatching { manager.registerNetworkCallback(request, callback) }
            .onSuccess { started = true }
            .onFailure { Log.w(TAG, "register network callback failed", it) }
    }

    @Synchronized
    fun stop() {
        if (!started) return
        started = false
        handler.removeCallbacksAndMessages(null)
        runCatching {
            connectivityManager?.unregisterNetworkCallback(callback)
        }
        networkInfos.clear()
        currentDnsList = emptyList()
        currentNetwork = null
    }

    @Synchronized
    private fun updateDns() {
        val preferred = networkInfos.entries.minByOrNull(::networkPriority)
        val dnsList = preferred
            ?.value
            ?.dnsList
            .orEmpty()
            .map { address -> address.asSocketAddressText(DNS_PORT) }
            .distinct()

        if (dnsList != currentDnsList) {
            currentDnsList = dnsList
            Log.i(TAG, "update kernel DNS: ${dnsList.joinToString(",")}")
            CoreManager.updateDns(dnsList.joinToString(","))
        }

        val network = preferred?.key ?: return
        if (currentNetwork != null && currentNetwork != network) {
            Log.i(TAG, "underlying network changed, reset kernel network")
            CoreManager.resetNetwork()
        }
        currentNetwork = network
    }

    private fun networkPriority(entry: Map.Entry<Network, NetworkInfo>): Int {
        val capabilities = connectivityManager?.getNetworkCapabilities(entry.key)
        return when {
            capabilities == null -> 100
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> 90
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> 0
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> 1
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                capabilities.hasTransport(NetworkCapabilities.TRANSPORT_USB) -> 2
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_BLUETOOTH) -> 3
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> 4
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM &&
                capabilities.hasTransport(NetworkCapabilities.TRANSPORT_SATELLITE) -> 5
            else -> 20
        } + entry.value.priorityPenalty
    }
}

private fun InetAddress.asSocketAddressText(port: Int): String = when (this) {
    is Inet6Address -> "[$hostAddress]:$port"
    is Inet4Address -> "$hostAddress:$port"
    else -> error("Unsupported address type: ${javaClass.name}")
}
