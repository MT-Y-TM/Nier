package com.nier.client.core

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import com.nier.client.vpn.NierTileService
import com.nier.client.vpn.NierVpnService
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import org.json.JSONArray
import org.json.JSONObject

/**
 * Flutter <-> Android 原生桥。
 *
 * MethodChannel "nier/core" 提供控制与查询；EventChannel "nier/events" 推送状态、
 * 流量与日志事件。
 */
class NierPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler, ActivityAware {

    companion object {
        private const val METHOD_CHANNEL = "nier/core"
        private const val EVENT_CHANNEL = "nier/events"
        private const val REQUEST_VPN = 0x4E01
    }

    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null
    private var context: Context? = null
    private var activity: Activity? = null
    private var pendingConsent: MethodChannel.Result? = null
    private val appExecutor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        CoreManager.attach(binding.applicationContext)
        methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL).also {
            it.setMethodCallHandler(this)
        }
        eventChannel = EventChannel(binding.binaryMessenger, EVENT_CHANNEL).also {
            it.setStreamHandler(this)
        }
        CoreManager.setEventSink(object : CoreManager.EventSink {
            override fun onEvent(event: Map<String, Any?>) {
                eventSink?.success(event)
            }
        })
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel?.setMethodCallHandler(null)
        eventChannel?.setStreamHandler(null)
        methodChannel = null
        eventChannel = null
        eventSink = null
        CoreManager.setEventSink(null)
        context = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        context?.let { CoreManager.attach(it) }
        events?.success(CoreManager.statusMap() + mapOf("type" to "state"))
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val ctx = context ?: run {
            result.error("no_context", "plugin not attached", null)
            return
        }
        when (call.method) {
            "status" -> result.success(CoreManager.statusMap())

            "coreVersion" -> result.success(CoreManager.coreVersion())

            "proxyPort" -> result.success(CoreManager.proxyPort())

            "prepareVpn" -> {
                val intent = VpnService.prepare(ctx)
                if (intent == null) {
                    result.success(true)
                } else {
                    val act = activity
                    if (act == null) {
                        result.success(false)
                    } else {
                        pendingConsent?.success(false)
                        pendingConsent = result
                        act.startActivityForResult(intent, REQUEST_VPN)
                    }
                }
            }

            "listInstalledApps" -> {
                appExecutor.execute {
                    try {
                        val pm = ctx.packageManager
                        val apps = pm.getInstalledApplications(PackageManager.GET_META_DATA)
                            .asSequence()
                            .filter { it.packageName != ctx.packageName }
                            .map { info ->
                                JSONObject().apply {
                                    put("package", info.packageName)
                                    put("label", pm.getApplicationLabel(info).toString())
                                    put(
                                        "system",
                                        (info.flags and android.content.pm.ApplicationInfo.FLAG_SYSTEM) != 0,
                                    )
                                }
                            }
                            .sortedBy { it.optString("label") }
                            .toList()
                        val payload = JSONArray(apps).toString()
                        mainHandler.post { result.success(payload) }
                    } catch (t: Throwable) {
                        mainHandler.post {
                            result.error("list_apps_failed", t.message ?: t.toString(), null)
                        }
                    }
                }
            }

            "appIcon" -> {
                val packageName = call.argument<String>("package")
                if (packageName.isNullOrEmpty()) {
                    result.error("bad_args", "package is required", null)
                    return
                }
                appExecutor.execute {
                    try {
                        val pm = ctx.packageManager
                        val drawable = pm.getApplicationIcon(packageName)
                        val size = (48 * ctx.resources.displayMetrics.density).toInt().coerceAtLeast(48)
                        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
                        val canvas = Canvas(bitmap)
                        drawable.setBounds(0, 0, size, size)
                        drawable.draw(canvas)
                        val output = ByteArrayOutputStream()
                        bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)
                        bitmap.recycle()
                        val bytes = output.toByteArray()
                        mainHandler.post { result.success(bytes) }
                    } catch (t: Throwable) {
                        mainHandler.post {
                            result.error("app_icon_failed", t.message ?: t.toString(), null)
                        }
                    }
                }
            }

            "startVpn" -> {
                val configPath = call.argument<String>("configPath")
                if (configPath.isNullOrEmpty()) {
                    result.error("bad_args", "configPath is required", null)
                    return
                }
                val stack = call.argument<String>("stack") ?: "mixed"
                val ipv6 = call.argument<Boolean>("ipv6") ?: false
                val routingMode = call.argument<String>("routingMode") ?: "off"
                val routingPackages = call.argument<List<String>>("routingPackages") ?: emptyList()
                val prepared = VpnService.prepare(ctx) == null
                if (!prepared) {
                    result.success(mapOf("ok" to false, "needPermission" to true, "error" to "需要授权 VPN"))
                    return
                }
                CoreManager.ensureInitialized(ctx)
                if (!CoreManager.isCoreAvailable()) {
                    result.success(mapOf("ok" to false, "error" to "内核未加载: ${CoreManager.lastError}"))
                    return
                }
                val intent = Intent(ctx, NierVpnService::class.java).apply {
                    action = NierVpnService.ACTION_START
                    putExtra(NierVpnService.EXTRA_CONFIG_PATH, configPath)
                    putExtra(NierVpnService.EXTRA_STACK, stack)
                    putExtra(NierVpnService.EXTRA_IPV6, ipv6)
                    putExtra(NierVpnService.EXTRA_ROUTING_MODE, routingMode)
                    putStringArrayListExtra(
                        NierVpnService.EXTRA_ROUTING_PACKAGES,
                        ArrayList(routingPackages),
                    )
                }
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        ctx.startForegroundService(intent)
                    } else {
                        ctx.startService(intent)
                    }
                    NierTileService.requestRefresh(ctx)
                    result.success(mapOf("ok" to true))
                } catch (t: Throwable) {
                    result.success(mapOf("ok" to false, "error" to (t.message ?: t.toString())))
                }
            }

            "canInstallApk" -> {
                val can = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    ctx.packageManager.canRequestPackageInstalls()
                } else {
                    true
                }
                result.success(can)
            }

            "openInstallPermissionSettings" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val intent = Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:${ctx.packageName}")
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    runCatching { ctx.startActivity(intent) }
                    result.success(true)
                } else {
                    result.success(false)
                }
            }

            "stopVpn" -> {
                val intent = Intent(ctx, NierVpnService::class.java).apply {
                    action = NierVpnService.ACTION_STOP
                }
                runCatching { ctx.startService(intent) }
                NierTileService.requestRefresh(ctx)
                result.success(null)
            }

            "setMode" -> {
                val mode = call.argument<String>("mode") ?: run {
                    result.error("bad_args", "mode is required", null)
                    return
                }
                CoreManager.setMode(mode) { ok -> result.success(ok) }
            }

            "queryProxies" -> CoreManager.queryProxies { json -> result.success(json) }

            "queryConnections" -> CoreManager.queryConnections { json -> result.success(json) }

            "queryProviders" -> CoreManager.queryProviders { json -> result.success(json) }

            "queryRules" -> CoreManager.queryRules { json -> result.success(json) }

            "queryTraffic" -> CoreManager.queryTraffic { json -> result.success(json) }

            "selectProxy" -> {
                val group = call.argument<String>("group")
                val name = call.argument<String>("name")
                if (group == null || name == null) {
                    result.error("bad_args", "group and name are required", null)
                    return
                }
                CoreManager.selectProxy(group, name) { ok -> result.success(ok) }
            }

            "healthCheck" -> {
                val group = call.argument<String>("group") ?: ""
                val concurrency = call.argument<Int>("concurrency") ?: 20
                CoreManager.healthCheck(group, concurrency) {
                    CoreManager.queryProxies { json -> result.success(json) }
                }
            }

            "closeConnection" -> {
                val id = call.argument<String>("id") ?: run {
                    result.error("bad_args", "id is required", null)
                    return
                }
                CoreManager.closeConnection(id) { ok -> result.success(ok) }
            }

            "closeAllConnections" -> CoreManager.closeAllConnections { result.success(null) }

            "updateProvider" -> {
                val type = call.argument<String>("type") ?: ""
                val name = call.argument<String>("name") ?: run {
                    result.error("bad_args", "name is required", null)
                    return
                }
                CoreManager.updateProvider(type, name) { ok -> result.success(ok) }
            }

            "validateConfig" -> {
                val path = call.argument<String>("path") ?: run {
                    result.error("bad_args", "path is required", null)
                    return
                }
                CoreManager.ensureInitialized(ctx)
                CoreManager.validateConfig(path) { error -> result.success(error) }
            }

            "loadConfig" -> {
                val path = call.argument<String>("path") ?: run {
                    result.error("bad_args", "path is required", null)
                    return
                }
                CoreManager.ensureInitialized(ctx)
                CoreManager.loadConfig(path) { error -> result.success(error) }
            }

            else -> result.notImplemented()
        }
    }

    /** 由 MainActivity 转发 VPN 授权结果，返回是否消费。 */
    fun onActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != REQUEST_VPN) return false
        val pending = pendingConsent
        pendingConsent = null
        pending?.success(resultCode == Activity.RESULT_OK)
        return true
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        binding.addActivityResultListener { requestCode, resultCode, _ ->
            onActivityResult(requestCode, resultCode)
        }
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        activity = null
    }
}
