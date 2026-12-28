package com.nier.client.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log
import com.nier.client.MainActivity
import com.nier.client.R
import com.nier.client.core.CoreManager
import com.nier.client.core.NierCore
import com.nier.client.core.TunOverrides
import com.nier.client.core.TunParams
import java.util.concurrent.atomic.AtomicBoolean

/**
 * VPN 服务：负责建立 TUN 设备（VpnService.Builder）、把 fd 交给 Go 内核、
 * 管理前台通知与生命周期。内核本身在应用进程内运行。
 */
class NierVpnService : VpnService() {

    companion object {
        private const val TAG = "NierVpnService"

        const val ACTION_START = "com.nier.client.action.START"
        const val ACTION_STOP = "com.nier.client.action.STOP"
        const val EXTRA_CONFIG_PATH = "config_path"
        const val EXTRA_STACK = "stack"
        const val EXTRA_IPV6 = "ipv6"
        const val EXTRA_ROUTING_MODE = "routing_mode"
        const val EXTRA_ROUTING_PACKAGES = "routing_packages"

        private const val CHANNEL_ID = "nier_vpn_status"
        private const val NOTIFICATION_ID = 0x4E49

        private const val TUN_MTU = 9000
        private const val TUN_IPV4_GATEWAY = "172.19.0.1"
        private const val TUN_IPV4_PREFIX = 30
        private const val TUN_IPV6_GATEWAY = "fdfe:dcba:9876::1"
        private const val TUN_IPV6_PREFIX = 126
        private const val TUN_PORTAL = "172.19.0.2"
        const val TUN_PORTAL6 = "fdfe:dcba:9876::2"

        @Volatile
        var isServiceAlive: Boolean = false
    }

    private val started = AtomicBoolean(false)

    @Volatile
    private var worker: Thread? = null

    @Volatile
    private var tunInterface: ParcelFileDescriptor? = null
    private var appRoutingMode: String = "off"
    private var appRoutingPackages: List<String> = emptyList()
    private var networkObserver: NetworkObserver? = null

    override fun onCreate() {
        super.onCreate()
        isServiceAlive = true
        CoreManager.attachContext(this)
        createNotificationChannel()
        NierTileService.requestRefresh(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                shutDown("用户停止")
                return START_NOT_STICKY
            }
        }

        val configPath = intent?.getStringExtra(EXTRA_CONFIG_PATH)
        val ipv6 = intent?.getBooleanExtra(EXTRA_IPV6, false) ?: false
        appRoutingMode = intent?.getStringExtra(EXTRA_ROUTING_MODE) ?: "off"
        appRoutingPackages = intent?.getStringArrayListExtra(EXTRA_ROUTING_PACKAGES)
            ?: emptyList()

        if (configPath.isNullOrEmpty()) {
            Log.e(TAG, "start without config path")
            stopSelf()
            return START_NOT_STICKY
        }
        isServiceAlive = true
        NierTileService.requestRefresh(this)
        startTunnel(configPath, ipv6)
        return START_NOT_STICKY
    }

    private fun startTunnel(configPath: String, ipv6: Boolean) {
        if (!started.compareAndSet(false, true)) {
            Log.w(TAG, "tunnel already started, ignore")
            return
        }
        startForegroundCompat(buildNotification("Nier", "正在启动内核…"))
        CoreManager.markStarting()
        CoreManager.onServiceCreate(this)
        CoreManager.ensureInitialized(this)
        networkObserver = NetworkObserver(this).also { it.start() }
        CoreManager.registerNotificationUpdater { up, down, upTotal, downTotal, memoryBytes, nodeSummary ->
            updateTrafficNotification(up, down, upTotal, downTotal, memoryBytes, nodeSummary)
        }

        worker = Thread({
            var error: String? = null
            try {
                error = CoreManager.startup(
                    configPath = configPath,
                    tunBuilder = { overrides -> establishTun(overrides, ipv6) },
                    onTunReady = { /* fd 已由 Go 接管 */ }
                )
            } catch (t: Throwable) {
                error = t.message ?: t.toString()
            }
            if (error == null) {
                CoreManager.markRunning()
                updateNotification("↑ 0 B/s   ↓ 0 B/s")
            } else {
                Log.e(TAG, "startup failed: $error")
                CoreManager.markError(error)
                shutDown(error)
            }
        }, "nier-vpn-start").apply { isDaemon = true }
        worker?.start()
    }

    private fun establishTun(overrides: TunOverrides, ipv6: Boolean): TunParams? {
        val mtu = overrides.mtu ?: TUN_MTU
        val stack = overrides.stack ?: "mixed"
        Log.i(TAG, "establish tun: mtu=$mtu stack=$stack ipv6=$ipv6")
        val builder = Builder()
            .setSession("Nier")
            .setMtu(mtu)
            .addAddress(TUN_IPV4_GATEWAY, TUN_IPV4_PREFIX)
            .addRoute("0.0.0.0", 0)
            .addDnsServer(TUN_PORTAL)
            .setBlocking(false)
            .setConfigureIntent(
                PendingIntent.getActivity(
                    this,
                    0,
                    Intent(this, MainActivity::class.java),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            )

        if (ipv6) {
            builder.addAddress(TUN_IPV6_GATEWAY, TUN_IPV6_PREFIX)
            builder.addRoute("::", 0)
            builder.addDnsServer(TUN_PORTAL6)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }
        builder.allowBypass()
        applyAppRouting(builder)

        val pfd = try {
            builder.establish()
        } catch (t: Throwable) {
            Log.e(TAG, "establish failed", t)
            null
        } ?: run {
            Log.e(TAG, "establish returned null (VPN permission missing?)")
            return null
        }

        val fd = pfd.detachFd()
        tunInterface = pfd
        val gateway = if (ipv6) "$TUN_IPV4_GATEWAY/$TUN_IPV4_PREFIX,$TUN_IPV6_GATEWAY/$TUN_IPV6_PREFIX"
        else "$TUN_IPV4_GATEWAY/$TUN_IPV4_PREFIX"
        val dns = if (ipv6) "$TUN_PORTAL,$TUN_PORTAL6" else TUN_PORTAL
        return TunParams(fd = fd, stack = stack, gateway = gateway, dns = dns)
    }

    private fun applyAppRouting(builder: Builder) {
        val packages = appRoutingPackages.filter { it.isNotBlank() && it != packageName }
        when (appRoutingMode) {
            "allow" -> {
                // 允许列表为空时等价于不启用，避免建立一条什么都不走的 VPN。
                if (packages.isEmpty()) return
                packages.forEach { pkg ->
                    runCatching { builder.addAllowedApplication(pkg) }
                        .onFailure { Log.w(TAG, "allow app failed: $pkg", it) }
                }
                // 自身也走 VPN，保证应用内更新检查/下载在受限网络下仍可用。
                runCatching { builder.addAllowedApplication(packageName) }
            }
            "block" -> {
                // 所选应用绕过 VPN，其余应用（含 Nier 自身）正常走代理。
                packages.forEach { pkg ->
                    runCatching { builder.addDisallowedApplication(pkg) }
                        .onFailure { Log.w(TAG, "block app failed: $pkg", it) }
                }
            }
        }
    }

    private fun shutDown(reason: String?) {
        if (!started.compareAndSet(true, false)) {
            isServiceAlive = false
            NierTileService.requestRefresh(this)
            return
        }
        // 先立即通知磁贴切换为停止态并撤掉前台通知，再释放 Go 内核资源，
        // 避免 shutdown() 阻塞导致通知栏/磁贴状态延迟。
        isServiceAlive = false
        CoreManager.registerNotificationUpdater(null)
        networkObserver?.stop()
        networkObserver = null
        CoreManager.markStopping()
        stopForegroundCompat()
        CoreManager.shutdown()
        runCatching { tunInterface?.close() }
        tunInterface = null
        CoreManager.onServiceDestroy()
        CoreManager.markStopped()
        stopSelf()
        Log.i(TAG, "tunnel stopped: ${reason ?: "ok"}")
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        Log.i(TAG, "task removed")
        // Recents swipe may tear down the service shortly after; sync tile state now.
        if (!started.get()) {
            isServiceAlive = false
            CoreManager.markStopped()
        }
        NierTileService.requestRefresh(this)
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        isServiceAlive = false
        runCatching { NierCore.nativeStopTun() }
        if (started.get()) {
            CoreManager.shutdown()
        }
        CoreManager.registerNotificationUpdater(null)
        CoreManager.onServiceDestroy()
        CoreManager.markStopped()
        NierTileService.requestRefresh(this)
        runCatching { tunInterface?.close() }
        tunInterface = null
        super.onDestroy()
    }

    override fun onRevoke() {
        Log.w(TAG, "VPN revoked by system")
        shutDown("VPN 权限被撤销")
        super.onRevoke()
    }

    // ===== 通知 =====

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        val channel = NotificationChannel(CHANNEL_ID, "VPN 状态", NotificationManager.IMPORTANCE_LOW).apply {
            description = "代理连接状态"
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(
        title: String?,
        text: String,
        bigText: String = text,
        subText: String? = null,
    ): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        if (!title.isNullOrBlank()) {
            builder.setContentTitle(title)
        }
        if (!subText.isNullOrBlank()) {
            builder.setSubText(subText)
        }
        return builder
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(bigText))
            .setSmallIcon(R.drawable.ic_nier_notification)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(contentIntent)
            .build()
    }

    private fun updateNotification(text: String) {
        runCatching {
            val manager = getSystemService(NotificationManager::class.java)
            manager.notify(NOTIFICATION_ID, buildNotification(null, text))
        }
    }

    /** 把实时速度、本次连接累计流量、内存占用与当前节点更新到通知栏。 */
    private fun updateTrafficNotification(
        up: Long,
        down: Long,
        upTotal: Long,
        downTotal: Long,
        memoryBytes: Long,
        nodeSummary: String?,
    ) {
        val modeLabel = when (CoreManager.mode) {
            CoreManager.MODE_DIRECT -> "直连"
            CoreManager.MODE_GLOBAL -> "全局"
            else -> "规则"
        }
        val text = "↑ ${formatBytes(up)}/s   ↓ ${formatBytes(down)}/s"
        val bigText = buildString {
            append("上行速度 ").append(formatBytes(up)).append("/s")
            append("   下行速度 ").append(formatBytes(down)).append("/s")
            append('\n')
            append("本次连接：上行 ").append(formatBytes(upTotal))
            append("   下行 ").append(formatBytes(downTotal))
            append('\n')
            append("内存占用：").append(formatBytes(memoryBytes))
            append("   模式：").append(modeLabel)
        }
        runCatching {
            val manager = getSystemService(NotificationManager::class.java)
            manager.notify(NOTIFICATION_ID, buildNotification(null, text, bigText, nodeSummary))
        }
    }

    private fun formatBytes(bytes: Long): String {
        if (bytes < 1024) return "$bytes B"
        val units = arrayOf("KB", "MB", "GB", "TB")
        var value = bytes.toDouble() / 1024
        var index = 0
        while (value >= 1024 && index < units.size - 1) {
            value /= 1024
            index++
        }
        return String.format("%.1f %s", value, units[index])
    }

    private fun startForegroundCompat(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIFICATION_ID, notification, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }
}
