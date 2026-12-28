package com.nier.client.vpn

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.util.Log
import com.nier.client.MainActivity
import com.nier.client.core.CoreManager
import java.io.File

/**
 * Android 下拉控制中心 / 通知栏快捷磁贴：
 * 点击即可启动/停止 Nier 当前选中的订阅配置。
 */
class NierTileService : TileService() {

    companion object {
        private const val TAG = "NierTileService"
        const val EXTRA_AUTO_CONNECT = "com.nier.client.extra.AUTO_CONNECT"

        /** 主动通知系统刷新控制中心磁贴状态（任何状态变化后立即同步）。 */
        fun requestRefresh(context: Context?) {
            if (context == null) return
            runCatching {
                requestListeningState(
                    context.applicationContext,
                    ComponentName(context.applicationContext, NierTileService::class.java),
                )
            }
        }
    }

    override fun onStartListening() {
        super.onStartListening()
        CoreManager.attachContext(this)
        refreshTile()
    }

    override fun onClick() {
        super.onClick()
        CoreManager.attachContext(this)
        // 若后台被杀导致服务已不在，但内存状态仍残留 RUNNING，先纠偏状态。
        val alive = NierVpnService.isServiceAlive
        if (!alive && (CoreManager.state == CoreManager.State.RUNNING ||
                CoreManager.state == CoreManager.State.STARTING)) {
            CoreManager.markStopped()
        }
        when (CoreManager.state) {
            CoreManager.State.RUNNING,
            CoreManager.State.STARTING -> {
                val stopIntent = Intent(this, NierVpnService::class.java).apply {
                    action = NierVpnService.ACTION_STOP
                }
                startService(stopIntent)
                updateTile(Tile.STATE_INACTIVE, "已断开")
            }

            else -> {
                val runtimeConfig = findCurrentRuntimeConfig()
                val vpnPrepared = VpnService.prepare(this) == null
                if (runtimeConfig != null && vpnPrepared) {
                    val startIntent = Intent(this, NierVpnService::class.java).apply {
                        action = NierVpnService.ACTION_START
                        putExtra(NierVpnService.EXTRA_CONFIG_PATH, runtimeConfig.absolutePath)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(startIntent)
                    } else {
                        startService(startIntent)
                    }
                    updateTile(Tile.STATE_ACTIVE, "连接中…")
                } else {
                    Log.i(TAG, "Opening MainActivity to authorize VPN or compose runtime config")
                    openAppAndConnect()
                }
            }
        }
    }

    private fun openAppAndConnect() {
        val intent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            putExtra(EXTRA_AUTO_CONNECT, true)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val pi = PendingIntent.getActivity(
                this,
                0x4E51,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            startActivityAndCollapse(pi)
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(intent)
        }
    }

    private fun findCurrentRuntimeConfig(): File? {
        val roots = listOfNotNull(
            filesDir,
            filesDir.parentFile?.let { File(it, "app_flutter") },
        )
        for (root in roots) {
            val profilesDir = File(root, "profiles")
            if (!profilesDir.isDirectory) continue

            val currentFile = File(root, "current_profile")
            val currentId = if (currentFile.isFile) {
                currentFile.readText().trim()
            } else {
                ""
            }
            if (currentId.isNotEmpty()) {
                val runtime = File(File(profilesDir, currentId), "runtime.yaml")
                if (runtime.isFile && runtime.length() > 0) {
                    return runtime
                }
            }
            val fallback = profilesDir.listFiles()
                ?.filter { it.isDirectory }
                ?.map { File(it, "runtime.yaml") }
                ?.firstOrNull { it.isFile && it.length() > 0 }
            if (fallback != null) {
                return fallback
            }
        }
        return null
    }

    private fun refreshTile() {
        val alive = NierVpnService.isServiceAlive
        if (!alive && (CoreManager.state == CoreManager.State.RUNNING ||
                CoreManager.state == CoreManager.State.STARTING)) {
            CoreManager.markStopped()
        }
        when (CoreManager.state) {
            CoreManager.State.RUNNING -> updateTile(Tile.STATE_ACTIVE, "已连接")
            CoreManager.State.STARTING -> updateTile(Tile.STATE_ACTIVE, "连接中…")
            CoreManager.State.STOPPING -> updateTile(Tile.STATE_INACTIVE, "断开中…")
            CoreManager.State.ERROR -> updateTile(Tile.STATE_INACTIVE, "连接失败")
            else -> updateTile(Tile.STATE_INACTIVE, "点击连接")
        }
    }

    private fun updateTile(state: Int, subtitle: String) {
        val tile = qsTile ?: return
        tile.label = "Nier"
        tile.state = state
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = subtitle
        }
        tile.updateTile()
    }
}
