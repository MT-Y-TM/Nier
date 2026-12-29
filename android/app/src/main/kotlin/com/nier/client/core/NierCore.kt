package com.nier.client.core

/**
 * 与内嵌 mihomo Go 内核通信的底层入口。
 *
 * 本地库 libniercore.so 由 tool/build_core.ps1 构建（Go cgo c-shared + JNI 桥接），
 * 内部封装 mihomo 的配置解析、TUN 监听器、代理组查询、连接统计与日志。
 */
object NierCore {
    @Volatile
    var available: Boolean = false
        private set

    @Volatile
    var loadError: String? = null
        private set

    init {
        try {
            System.loadLibrary("niercore")
            available = true
        } catch (t: Throwable) {
            loadError = t.message ?: t.toString()
            available = false
        }
    }

    external fun nativeInit(home: String, versionName: String, sdkVersion: Int)

    external fun nativeLoadConfig(path: String): String?

    external fun nativeValidateConfig(path: String): String?

    external fun nativeStop()

    external fun nativeCoreVersion(): String

    external fun nativeLastError(): String?

    external fun nativeStartTun(fd: Int, stack: String, gateway: String, dns: String): Int

    external fun nativeStopTun()

    external fun nativeQueryMode(): String

    external fun nativeSetMode(mode: String): Boolean

    external fun nativeQueryTraffic(): String?

    external fun nativeQueryTunConfig(): String?

    external fun nativeQueryRules(): String?

    external fun nativeQueryProxies(): String?

    external fun nativeSelectProxy(group: String, name: String): Boolean

    external fun nativeHealthCheck(name: String, concurrency: Int)

    external fun nativeHealthCheckAll(concurrency: Int)

    external fun nativeQueryConnections(): String?

    external fun nativeCloseConnection(id: String): Boolean

    external fun nativeCloseAllConnections()

    external fun nativeUpdateDns(value: String)

    external fun nativeResetNetwork()

    external fun nativeQueryProviders(): String?

    external fun nativeUpdateProvider(providerType: String, name: String): Boolean

    external fun nativeSubscribeLog()

    external fun nativeSetSocketProtector(protector: SocketProtector?)

    external fun nativeSetLogListener(listener: LogListener?)

    external fun nativeSetProcessResolver(resolver: ProcessResolver?)
}

/** 内核 socket 保护回调：交给 VpnService.protect 避免流量回环。 */
interface SocketProtector {
    fun protect(fd: Int): Boolean
}

/** 内核日志回调。 */
interface LogListener {
    fun onLog(json: String)
}

/** Android 进程/包名解析回调（供单应用监控与 PROCESS-NAME 规则使用）。 */
interface ProcessResolver {
    fun resolveProcess(protocol: Int, srcIp: String, srcPort: Int, dstIp: String, dstPort: Int): String?
    fun resolveUidPackage(uid: Int): String?
}
