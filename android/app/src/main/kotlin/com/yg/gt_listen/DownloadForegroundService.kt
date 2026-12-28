package com.yg.gt_listen

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.ServiceCompat

/**
 * 离线下载专用前台服务（Android 14+ dataSync）。
 *
 * 与媒体播放的 AudioService 分开：下载是数据同步，不该占用 mediaPlayback 类型，
 * 也不依赖 Activity / FlutterEngine，进程级只使用 applicationContext。
 * 后台启动被系统拒绝时由 MainActivity 捕获并回退普通通知，本服务不抛异常。
 */
class DownloadForegroundService : Service() {
    companion object {
        const val ACTION_PROGRESS = "com.yg.gt_listen.download.PROGRESS"
        const val ACTION_DONE = "com.yg.gt_listen.download.DONE"
        const val ACTION_CLEAR = "com.yg.gt_listen.download.CLEAR"
        const val EXTRA_TEXT = "text"
        const val EXTRA_PERCENT = "percent"
        const val EXTRA_INDETERMINATE = "indeterminate"

        @Volatile
        var isForegroundRunning: Boolean = false
            private set

        fun progressIntent(
            ctx: Context,
            text: String,
            percent: Int,
            indeterminate: Boolean,
        ): Intent = Intent(ctx, DownloadForegroundService::class.java).apply {
            action = ACTION_PROGRESS
            putExtra(EXTRA_TEXT, text)
            putExtra(EXTRA_PERCENT, percent)
            putExtra(EXTRA_INDETERMINATE, indeterminate)
        }

        fun doneIntent(ctx: Context, text: String): Intent =
            Intent(ctx, DownloadForegroundService::class.java).apply {
                action = ACTION_DONE
                putExtra(EXTRA_TEXT, text)
            }

        fun clearIntent(ctx: Context): Intent =
            Intent(ctx, DownloadForegroundService::class.java).apply {
                action = ACTION_CLEAR
            }
    }

    private var foregroundActive = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            when (intent?.action) {
                ACTION_PROGRESS -> handleProgress(intent)
                ACTION_DONE -> handleDone(intent)
                ACTION_CLEAR -> handleClear()
                else -> stopSelfSafely()
            }
        } catch (_: Exception) {
            // 通知构建 / startForeground 失败都不能让下载链路崩溃；
            // MainActivity 侧已有普通通知兜底。
            stopSelfSafely()
        }
        return START_NOT_STICKY
    }

    private fun handleProgress(intent: Intent) {
        val text = intent.getStringExtra(EXTRA_TEXT) ?: ""
        val percent = intent.getIntExtra(EXTRA_PERCENT, 0)
        val indeterminate = intent.getBooleanExtra(EXTRA_INDETERMINATE, false)
        val notification = MiuiIsland.buildDownloadNotification(
            applicationContext,
            text,
            percent,
            indeterminate,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            // Android 10+ 可带 serviceType；Android 14+ (API 34) 起 dataSync 是强制要求
            startForeground(
                MiuiIsland.DOWNLOAD_NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else {
            @Suppress("DEPRECATION")
            startForeground(MiuiIsland.DOWNLOAD_NOTIFICATION_ID, notification)
        }
        foregroundActive = true
        isForegroundRunning = true
    }

    private fun handleDone(intent: Intent) {
        val text = intent.getStringExtra(EXTRA_TEXT) ?: ""
        exitForeground()
        MiuiIsland.showDownloadDone(applicationContext, text)
        stopSelfSafely()
    }

    private fun handleClear() {
        exitForeground()
        MiuiIsland.clearDownload(applicationContext)
        stopSelfSafely()
    }

    private fun exitForeground() {
        if (foregroundActive) {
            try {
                ServiceCompat.stopForeground(
                    this,
                    ServiceCompat.STOP_FOREGROUND_REMOVE,
                )
            } catch (_: Exception) {
                // 服务已不在前台时忽略。
            }
            foregroundActive = false
            isForegroundRunning = false
        }
    }

    private fun stopSelfSafely() {
        try {
            stopSelf()
        } catch (_: Exception) {
            // 进程收尾中。
        }
    }

    /**
     * Android 15 (API 35) 前台服务超时回调：必须在数秒内退出前台并停服，
     * 否则系统抛 ForegroundServiceDidNotStopInTimeException。
     */
    override fun onTimeout(startId: Int, fgsType: Int) {
        super.onTimeout(startId, fgsType)
        exitForeground()
        MiuiIsland.clearDownload(applicationContext)
        stopSelfSafely()
    }

    override fun onDestroy() {
        exitForeground()
        isForegroundRunning = false
        super.onDestroy()
    }
}
