package com.nier.client.core

import android.app.ActivityManager
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.VpnService
import android.os.Build
import android.os.Debug
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import com.nier.client.vpn.NierTileService
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.InetSocketAddress
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/**
 * 内核与 VPN 生命周期管理：持有全局状态、执行内核调用、向 Flutter 推送事件。
 *
 * 位于应用主进程；NierVpnService 与 Flutter UI 共享同一进程。
 */
object CoreManager : LogListener, SocketProtector, ProcessResolver {

    private const val TAG = "NierCore"
    const val MODE_DIRECT = "direct"
    const val MODE_RULE = "rule"
    const val MODE_GLOBAL = "global"

    enum class State { STOPPED, STARTING, RUNNING, STOPPING, ERROR }

    interface EventSink {
        fun onEvent(event: Map<String, Any?>)
    }

    @Volatile
    private var eventSink: EventSink? = null

    @Volatile
    var state: State = State.STOPPED
        private set

    @Volatile
    var lastError: String? = null
        private set

    @Volatile
    private var activeConfigPath: String? = null

    @Volatile
    var startTime: Long = 0L
        private set

    @Volatile
    var mode: String = MODE_RULE
        private set

    @Volatile
    private var appContext: Context? = null

    @Volatile
    private var coreInitialized = false

    @Volatile
    private var vpnService: VpnService? = null

    private val ioExecutor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "nier-core-io").apply { isDaemon = true }
    }
    // 测速单独使用线程池，避免阻塞 selectProxy / 查询等交互操作。
    private val healthCheckExecutor = Executors.newFixedThreadPool(4) { r ->
        Thread(r, "nier-health").apply { isDaemon = true }
    }
    private val mainHandler = Handler(Looper.getMainLooper())
    private val uidPackageCache = ConcurrentHashMap<Int, String>()
    private var trafficTimer: Runnable? = null

    override fun resolveProcess(
        protocol: Int,
        srcIp: String,
        srcPort: Int,
        dstIp: String,
        dstPort: Int
    ): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val ctx = appContext ?: return null
        return runCatching {
            val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return null
            val uid = cm.getConnectionOwnerUid(
                protocol,
                InetSocketAddress(srcIp, srcPort),
                InetSocketAddress(dstIp, dstPort)
            )
            if (uid <= 0) null else resolveUidPackage(uid)
        }.getOrNull()
    }

    override fun resolveUidPackage(uid: Int): String? {
        if (uid <= 0) return null
        uidPackageCache[uid]?.let { return it.ifEmpty { null } }
        val ctx = appContext ?: return null
        val pkg = runCatching {
            ctx.packageManager.getPackagesForUid(uid)?.firstOrNull()
        }.getOrNull()
        if (uidPackageCache.size > 512) uidPackageCache.clear()
        uidPackageCache[uid] = pkg ?: ""
        return pkg
    }

    fun attach(context: Context): CoreManager {
        appContext = context.applicationContext
        return this
    }

    fun setEventSink(sink: EventSink?) {
        eventSink = sink
    }

    fun isCoreAvailable(): Boolean = NierCore.available

    fun coreVersion(): String = if (NierCore.available) runCatching { NierCore.nativeCoreVersion() }.getOrDefault("unknown") else "unavailable"

    /** 初始化内核（幂等）。必须在任何内核调用前执行。 */
    @Synchronized
    fun ensureInitialized(context: Context) {
        if (coreInitialized) return
        val ctx = context.applicationContext
        appContext = ctx
        if (!NierCore.available) {
            lastError = NierCore.loadError ?: "native core not loaded"
            Log.e(TAG, "core unavailable: $lastError")
            return
        }
        val home = File(ctx.filesDir, "core").apply { mkdirs() }
        // 首次启动时把内置 GeoIP/GeoSite 数据解压到内核工作目录：
        // 部分网络环境无法访问地理数据库下载源，GEOIP 规则会因此加载失败。
        ensureGeoAssets(ctx, home)
        val versionName = runCatching {
            ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName
        }.getOrNull() ?: "0.0.0"
        NierCore.nativeInit(home.absolutePath, versionName, android.os.Build.VERSION.SDK_INT)
        NierCore.nativeSetSocketProtector(this)
        NierCore.nativeSetLogListener(this)
        NierCore.nativeSetProcessResolver(this)
        NierCore.nativeSubscribeLog()
        coreInitialized = true
        mode = runCatching { NierCore.nativeQueryMode() }.getOrDefault(MODE_RULE)
        Log.i(TAG, "core initialized, version=${coreVersion()}, home=${home.absolutePath}")
        emitState()
    }

    /** 把 assets/geo 下的地理数据库复制到内核工作目录（已存在则跳过）。 */
    private fun ensureGeoAssets(context: Context, home: File) {
        extractAsset(context, "geo/geoip.metadb", File(home, "geoip.metadb"))
        extractAsset(context, "geo/geosite.dat", File(home, "GeoSite.dat"))
    }

    private fun extractAsset(context: Context, assetName: String, target: File) {
        if (target.exists() && target.length() > 0L) return
        try {
            target.parentFile?.mkdirs()
            context.assets.open(assetName).use { input ->
                java.io.FileOutputStream(target).use { output ->
                    input.copyTo(output, 64 * 1024)
                }
            }
            Log.i(TAG, "geo asset extracted: ${target.name} (${target.length()} bytes)")
        } catch (t: Throwable) {
            Log.w(TAG, "extract geo asset failed: $assetName: ${t.message}")
        }
    }

    /** VpnService 建立 TUN 之前调用，注册 protect 目标。 */
    fun onServiceCreate(service: VpnService) {
        vpnService = service
        if (NierCore.available) {
            NierCore.nativeSetSocketProtector(this)
        }
    }

    fun onServiceDestroy() {
        vpnService = null
    }

    override fun protect(fd: Int): Boolean {
        val service = vpnService ?: return false
        return runCatching { service.protect(fd) }.getOrDefault(false)
    }

    override fun onLog(json: String) {
        val map = runCatching {
            val obj = JSONObject(json)
            mapOf<String, Any?>(
                "type" to "log",
                "level" to obj.optString("level", "info"),
                "message" to obj.optString("message", ""),
                "time" to obj.optLong("time", System.currentTimeMillis())
            )
        }.getOrNull() ?: mapOf("type" to "log", "level" to "info", "message" to json)
        if (BuildConfigCompat.DEBUG_LOG) {
            Log.d(TAG, "${map["level"]}: ${map["message"]}")
        }
        emit(map)
    }

    private fun emit(event: Map<String, Any?>) {
        val sink = eventSink ?: return
        mainHandler.post { sink.onEvent(event) }
    }

    fun statusMap(): Map<String, Any?> = mapOf(
        "state" to state.name.lowercase(),
        "mode" to mode,
        "error" to lastError,
        "startTime" to startTime,
        "coreVersion" to coreVersion(),
        "coreAvailable" to NierCore.available
    )

    fun attachContext(context: Context?) {
        if (context != null) {
            appContext = context.applicationContext
        }
    }

    private fun emitState() {
        emit(statusMap() + mapOf("type" to "state"))
        NierTileService.requestRefresh(appContext)
    }

    fun markStarting() {
        state = State.STARTING
        lastError = null
        startTime = 0L
        emitState()
    }

    fun markRunning() {
        state = State.RUNNING
        startTime = System.currentTimeMillis()
        mode = runCatching { NierCore.nativeQueryMode() }.getOrDefault(mode)
        emitState()
        startTrafficLoop()
        Log.i(TAG, "core running, mode=$mode")
    }

    fun markError(message: String?) {
        state = State.ERROR
        lastError = message
        stopTrafficLoop()
        emitState()
        Log.e(TAG, "core error: $message")
    }

    fun markStopped() {
        state = State.STOPPED
        startTime = 0L
        stopTrafficLoop()
        emitState()
        Log.i(TAG, "core stopped")
    }

    fun markStopping() {
        state = State.STOPPING
        emitState()
    }

    // ===== 内核操作（均在 IO 线程执行） =====

    /** 启动流程：加载配置 → 建立 TUN → 启动 TUN 监听。返回 null 表示成功，否则错误信息。 */
    fun startup(configPath: String, tunBuilder: (TunOverrides) -> TunParams?, onTunReady: (Int) -> Unit): String? {
        if (!NierCore.available) {
            return NierCore.loadError ?: "native core not loaded"
        }
        val err = NierCore.nativeLoadConfig(configPath)
        if (err == null) {
            activeConfigPath = configPath
        }
        if (err != null) {
            return "配置加载失败: $err"
        }
        val overrides = queryTunOverrides()
        val params = tunBuilder(overrides) ?: return "无法建立 VPN 接口"
        val fd = params.fd
        val tunErr = NierCore.nativeStartTun(fd, params.stack, params.gateway, params.dns)
        if (tunErr != 0) {
            return "TUN 启动失败: ${NierCore.nativeLastError() ?: "unknown"}"
        }
        onTunReady(fd)
        return null
    }

    /** 读取当前配置里的 TUN 覆写参数（stack / mtu）。 */
    fun queryTunOverrides(): TunOverrides {
        if (!NierCore.available) return TunOverrides(null, null)
        val json = runCatching { NierCore.nativeQueryTunConfig() }.getOrNull() ?: return TunOverrides(null, null)
        return runCatching {
            val obj = JSONObject(json)
            val stack = obj.optString("stack", "").trim().ifEmpty { null }
            val mtu = obj.optInt("mtu", 0).takeIf { it > 0 }
            TunOverrides(stack, mtu)
        }.getOrDefault(TunOverrides(null, null))
    }

    fun shutdown() {
        if (!NierCore.available) return
        runCatching { NierCore.nativeStopTun() }
        runCatching { NierCore.nativeStop() }
        coreInitialized = false
    }

    fun setMode(newMode: String, callback: (Boolean) -> Unit) {
        ioExecutor.execute {
            val ok = if (NierCore.available) {
                NierCore.nativeSetMode(newMode).also { if (it) mode = newMode.lowercase() }
            } else false
            mainHandler.post {
                if (ok) emitState()
                callback(ok)
            }
        }
    }

    /** 当前运行配置的本地代理端口；未运行时为 0。 */
    fun proxyPort(): Int {
        if (state != State.RUNNING) return 0
        val path = activeConfigPath ?: return 0
        return try {
            Regex("(?m)^\\s*mixed-port\\s*:\\s*(\\d+)")
                .find(File(path).readText())
                ?.groupValues
                ?.getOrNull(1)
                ?.toIntOrNull()
                ?: 0
        } catch (_: Throwable) {
            0
        }
    }
    fun validateConfig(path: String, callback: (String?) -> Unit) {
        ioExecutor.execute {
            val error = if (NierCore.available) NierCore.nativeValidateConfig(path) else "核心不可用"
            mainHandler.post { callback(error) }
        }
    }

    fun loadConfig(path: String, callback: (String?) -> Unit) {
        ioExecutor.execute {
            val error = if (NierCore.available) NierCore.nativeLoadConfig(path) else "核心不可用"
            if (error == null) activeConfigPath = path
            mainHandler.post {
                if (error == null && state == State.RUNNING) {
                    mode = runCatching { NierCore.nativeQueryMode() }.getOrDefault(mode)
                    emitState()
                }
                callback(error)
            }
        }
    }

    fun queryProxies(callback: (String?) -> Unit) = queryAsync({ if (NierCore.available) NierCore.nativeQueryProxies() else null }, callback)

    fun queryConnections(callback: (String?) -> Unit) = queryAsync({ if (NierCore.available) NierCore.nativeQueryConnections() else null }, callback)

    fun queryRules(callback: (String?) -> Unit) = queryAsync({ if (NierCore.available) NierCore.nativeQueryRules() else null }, callback)

    /** 底层网络 DNS 变化时更新内核系统 DNS。 */
    fun updateDns(value: String) {
        ioExecutor.execute {
            if (NierCore.available) {
                runCatching { NierCore.nativeUpdateDns(value) }
            }
        }
    }

    /** 底层网络切换后关闭旧网络上的连接池并清空 DNS 缓存。 */
    fun resetNetwork() {
        ioExecutor.execute {
            if (NierCore.available) {
                runCatching { NierCore.nativeResetNetwork() }
            }
        }
    }

    fun queryProviders(callback: (String?) -> Unit) = queryAsync({ if (NierCore.available) NierCore.nativeQueryProviders() else null }, callback)

    fun queryTraffic(callback: (String?) -> Unit) = queryAsync({ if (NierCore.available) NierCore.nativeQueryTraffic() else null }, callback)

    private fun queryAsync(block: () -> String?, callback: (String?) -> Unit) {
        ioExecutor.execute {
            val result = runCatching(block).getOrNull()
            mainHandler.post { callback(result) }
        }
    }

    fun selectProxy(group: String, name: String, callback: (Boolean) -> Unit) {
        ioExecutor.execute {
            val ok = if (NierCore.available) NierCore.nativeSelectProxy(group, name) else false
            mainHandler.post { callback(ok) }
        }
    }

    fun healthCheck(group: String, concurrency: Int, callback: (Boolean) -> Unit) {
        healthCheckExecutor.execute {
            if (NierCore.available) {
                if (group.isEmpty()) {
                    NierCore.nativeHealthCheckAll(concurrency)
                } else {
                    NierCore.nativeHealthCheck(group, concurrency)
                }
            }
            mainHandler.post { callback(true) }
        }
    }

    fun closeConnection(id: String, callback: (Boolean) -> Unit) {
        ioExecutor.execute {
            val ok = if (NierCore.available) NierCore.nativeCloseConnection(id) else false
            mainHandler.post { callback(ok) }
        }
    }

    fun closeAllConnections(callback: () -> Unit) {
        ioExecutor.execute {
            if (NierCore.available) NierCore.nativeCloseAllConnections()
            mainHandler.post { callback() }
        }
    }

    fun updateProvider(type: String, name: String, callback: (Boolean) -> Unit) {
        ioExecutor.execute {
            val ok = if (NierCore.available) NierCore.nativeUpdateProvider(type, name) else false
            mainHandler.post { callback(ok) }
        }
    }

    // ===== 流量轮询 =====

    /** 通知栏更新回调：由 NierVpnService 注册，用于展示实时速度/累计流量/内存占用/当前节点。 */
    @Volatile
    var notificationUpdater: ((up: Long, down: Long, upTotal: Long, downTotal: Long, memoryBytes: Long, nodeSummary: String?) -> Unit)? = null

    fun registerNotificationUpdater(updater: ((Long, Long, Long, Long, Long, String?) -> Unit)?) {
        notificationUpdater = updater
    }

    private fun resolveNodeSummary(): String? {
        if (!NierCore.available) return null
        if (mode == MODE_DIRECT) return "直连"
        val proxiesJson = runCatching { NierCore.nativeQueryProxies() }.getOrNull() ?: return null
        val groupsArray = runCatching { JSONArray(proxiesJson) }.getOrNull() ?: return null
        if (groupsArray.length() == 0) return null

        val groupNow = HashMap<String, String>()
        val nodeDelays = HashMap<String, Int>()
        var firstGroup: String? = null
        for (i in 0 until groupsArray.length()) {
            val g = groupsArray.optJSONObject(i) ?: continue
            val name = g.optString("name", "")
            if (name.isEmpty()) continue
            if (firstGroup == null) firstGroup = name
            groupNow[name] = g.optString("now", "")
            val proxies = g.optJSONArray("proxies") ?: continue
            for (j in 0 until proxies.length()) {
                val p = proxies.optJSONObject(j) ?: continue
                val pName = p.optString("name", "")
                if (pName.isNotEmpty() && !nodeDelays.containsKey(pName)) {
                    nodeDelays[pName] = p.optInt("delay", 0)
                }
            }
        }

        var target: String? = if (mode == MODE_GLOBAL) "GLOBAL" else null
        if (target == null) {
            val rulesJson = runCatching { NierCore.nativeQueryRules() }.getOrNull()
            val rulesArray = rulesJson?.let { runCatching { JSONArray(it) }.getOrNull() }
            if (rulesArray != null) {
                for (i in rulesArray.length() - 1 downTo 0) {
                    val r = rulesArray.optJSONObject(i) ?: continue
                    if (r.optString("type", "").equals("match", ignoreCase = true)) {
                        val adapter = r.optString("adapter", "")
                        if (adapter.isNotEmpty()) {
                            target = adapter
                            break
                        }
                    }
                }
            }
            if (target == null) target = firstGroup
        }
        val start = target ?: return null

        var current = start
        for (depth in 0 until 12) {
            val next = groupNow[current]?.trim().orEmpty()
            if (next.isEmpty() || next == current) break
            current = next
        }
        val delay = nodeDelays[current] ?: 0
        return when {
            delay in 1 until 65535 -> "$current · ${delay}ms"
            delay >= 65535 -> "$current · 超时"
            else -> current
        }
    }

    private fun processMemoryBytes(): Long {
        val ctx = appContext ?: return 0L
        return runCatching {
            val manager = ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val info = manager.getProcessMemoryInfo(intArrayOf(Process.myPid())).firstOrNull()
                ?: return 0L
            info.totalPss.toLong() * 1024L
        }.getOrDefault(0L)
    }

    private fun startTrafficLoop() {
        stopTrafficLoop()
        var tick = 0
        val runnable = object : Runnable {
            override fun run() {
                if (state != State.RUNNING) return
                val json = runCatching { if (NierCore.available) NierCore.nativeQueryTraffic() else null }.getOrNull()
                if (json != null) {
                    runCatching {
                        val obj = JSONObject(json)
                        val up = obj.optLong("up")
                        val down = obj.optLong("down")
                        val upTotal = obj.optLong("upTotal")
                        val downTotal = obj.optLong("downTotal")
                        emit(
                            mapOf(
                                "type" to "traffic",
                                "up" to up,
                                "down" to down,
                                "upTotal" to upTotal,
                                "downTotal" to downTotal
                            )
                        )
                        // 通知栏每 5 秒刷新一次，避免系统因更新过快而限流/折叠
                        tick++
                        if (tick % 5 == 1) {
                            val updater = notificationUpdater
                            if (updater != null) {
                                ioExecutor.execute {
                                    val mem = processMemoryBytes()
                                    val node = resolveNodeSummary()
                                    updater.invoke(up, down, upTotal, downTotal, mem, node)
                                }
                            }
                        }
                    }
                }
                mainHandler.postDelayed(this, 1000L)
            }
        }
        trafficTimer = runnable
        mainHandler.postDelayed(runnable, 1000L)
    }

    private fun stopTrafficLoop() {
        trafficTimer?.let { mainHandler.removeCallbacks(it) }
        trafficTimer = null
    }

    /** SDK 版本与调试开关的轻量封装，避免引入 BuildConfig 依赖排序问题。 */
    object BuildConfigCompat {
        val DEBUG_LOG: Boolean = true
    }
}

/** 配置覆写提供建立 TUN 的可选参数。 */
data class TunOverrides(val stack: String?, val mtu: Int?)

/** 建立 TUN 所需参数。 */
data class TunParams(
    val fd: Int,
    val stack: String,
    val gateway: String,
    val dns: String
)
