package com.yg.gt_listen

import android.app.ActivityManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import java.lang.reflect.Method

/**
 * 小米超级岛（焦点通知）能力探测。
 *
 * HyperOS 对媒体播放类应用的做法是「接入系统媒体通知后自动上岛」，不要求单独
 * 申请运营类焦点通知权限；但能不能上岛取决于三件事，全都要在真机上读出来才算数：
 * 1. 系统带不带 island 特性（persist.sys.feature.island）；
 * 2. 焦点通知协议版本（notification_focus_protocol，只有 3 = OS3 才有超级岛）；
 * 3. 本应用有没有开焦点通知权限。
 *
 * 这里只做只读查询和通知通道预建，不伪造任何系统行为。
 */
object MiuiIsland {
    /** 媒体通知通道。必须和 Flutter 侧 androidNotificationChannelId 一致。 */
    const val MEDIA_CHANNEL_ID = "com.yg.gt_listen.channel.audio.v2"
    const val MEDIA_CHANNEL_NAME = "gt_music 播放"

    /** 换掉 v1 通道的原因：旧通道是 audio_service 用 IMPORTANCE_LOW 建的，
     * Android 一旦创建通道就不允许应用再改 importance（只能用户改），
     * 所以只能在应用启动时用更高等级抢建一个全新的通道 id。 */
    private const val LEGACY_CHANNEL_ID = "com.yg.gt_listen.channel.audio"

    private const val NM_IMPORTANCE_NONE = 0
    private const val NM_IMPORTANCE_MIN = 1
    private const val NM_IMPORTANCE_LOW = 2
    private const val NM_IMPORTANCE_DEFAULT = 3
    private const val NM_IMPORTANCE_HIGH = 4

    /** 在 AudioService 建通道之前抢先建好：系统只保留首次创建的 importance。 */
    fun ensureMediaChannel(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(MEDIA_CHANNEL_ID) != null) return
        val ch = NotificationChannel(
            MEDIA_CHANNEL_ID,
            MEDIA_CHANNEL_NAME,
            NotificationManager.IMPORTANCE_DEFAULT,
        )
        ch.description = "播放进度与上一集/下一集控制"
        // 抬高 importance 只为让系统把媒体通知当成「活跃媒体」对待，
        // 不能因此开始响铃震动 —— 听书 app 的常驻通知必须安静。
        ch.setSound(null, null)
        ch.enableVibration(false)
        ch.enableLights(false)
        ch.setShowBadge(false)
        ch.lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
        nm.createNotificationChannel(ch)
    }

    /** 下载进度通知（应用外也能看到）。 */
    const val DOWNLOAD_CHANNEL_ID = "com.yg.gt_listen.channel.download"
    private const val DOWNLOAD_CHANNEL_NAME = "gt_music 下载"
    const val DOWNLOAD_NOTIFICATION_ID = 0x0D01

    fun ensureDownloadChannel(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(DOWNLOAD_CHANNEL_ID) != null) return
        val ch = NotificationChannel(
            DOWNLOAD_CHANNEL_ID,
            DOWNLOAD_CHANNEL_NAME,
            NotificationManager.IMPORTANCE_LOW,
        )
        ch.description = "显示整本 / 单集下载进度"
        ch.setSound(null, null)
        ch.enableVibration(false)
        ch.enableLights(false)
        ch.setShowBadge(false)
        ch.lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        nm.createNotificationChannel(ch)
    }

    /** 供前台服务与降级通知共用的进度通知构建（保持原有样式与渠道）。 */
    fun buildDownloadNotification(
        ctx: Context,
        text: String,
        percent: Int,
        indeterminate: Boolean,
    ): Notification {
        ensureDownloadChannel(ctx)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(ctx, DOWNLOAD_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(ctx)
        }
        builder
            .setSmallIcon(R.drawable.ic_stat_gt_listen)
            .setContentTitle("gt_music 正在下载")
            .setContentText(text)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setShowWhen(false)
        if (indeterminate) {
            builder.setProgress(0, 0, true)
        } else {
            builder.setProgress(100, percent.coerceIn(0, 100), false)
        }
        return builder.build()
    }

    fun showDownload(ctx: Context, text: String, percent: Int, indeterminate: Boolean) {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(DOWNLOAD_NOTIFICATION_ID, buildDownloadNotification(ctx, text, percent, indeterminate))
    }

    /** 完成通知构建（非 ongoing、可自动取消）。 */
    fun buildDownloadDoneNotification(ctx: Context, text: String): Notification {
        ensureDownloadChannel(ctx)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(ctx, DOWNLOAD_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(ctx)
        }
        builder
            .setSmallIcon(R.drawable.ic_stat_gt_listen)
            .setContentTitle("gt_music 下载完成")
            .setContentText(text)
            .setOnlyAlertOnce(true)
            .setAutoCancel(true)
            .setOngoing(false)
            .setProgress(0, 0, false)
        return builder.build()
    }

    fun showDownloadDone(ctx: Context, text: String) {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(DOWNLOAD_NOTIFICATION_ID, buildDownloadDoneNotification(ctx, text))
    }

    fun clearDownload(ctx: Context) {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(DOWNLOAD_NOTIFICATION_ID)
    }

    /** 反射 android.os.SystemProperties.getBoolean —— 只有 HyperOS 才有这个键。 */
    private fun systemBoolean(key: String, def: Boolean): Boolean =
        try {
            val clazz = Class.forName("android.os.SystemProperties")
            val m: Method = clazz.getDeclaredMethod("getBoolean", String::class.java, Boolean::class.javaPrimitiveType)
            m.isAccessible = true
            (m.invoke(null, key, def) as? Boolean) ?: def
        } catch (_: Throwable) {
            def
        }

    private fun systemString(key: String): String =
        try {
            val clazz = Class.forName("android.os.SystemProperties")
            val m: Method = clazz.getDeclaredMethod("get", String::class.java)
            m.isAccessible = true
            (m.invoke(null, key) as? String) ?: ""
        } catch (_: Throwable) {
            ""
        }

    fun isIslandSupported(): Boolean = systemBoolean("persist.sys.feature.island", false)

    /** 1 = OS1，2 = OS2，3 = OS3（只有 OS3 有超级岛）。0 = 读不到。 */
    fun focusProtocolVersion(ctx: Context): Int =
        try {
            Settings.System.getInt(ctx.contentResolver, "notification_focus_protocol", 0)
        } catch (_: Throwable) {
            0
        }

    /** SystemUI 侧查询焦点通知开关，耗时操作（跨进程 call）。 */
    fun hasFocusPermission(ctx: Context): Boolean =
        try {
            val uri = Uri.parse("content://miui.statusbar.notification.public")
            val extras = Bundle()
            extras.putString("package", ctx.packageName)
            val b = ctx.contentResolver.call(uri, "canShowFocus", null, extras)
            b?.getBoolean("canShowFocus", false) ?: false
        } catch (_: Throwable) {
            false
        }

    private fun importanceOf(ctx: Context, id: String): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return -1
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        return nm.getNotificationChannel(id)?.importance ?: -1
    }

    fun notificationsEnabled(ctx: Context): Boolean =
        try {
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.areNotificationsEnabled()
        } catch (_: Throwable) {
            true
        }

    private fun importanceLabel(v: Int): String = when (v) {
        -1 -> "未创建"
        NM_IMPORTANCE_NONE -> "关闭"
        NM_IMPORTANCE_MIN -> "MIN"
        NM_IMPORTANCE_LOW -> "LOW"
        NM_IMPORTANCE_DEFAULT -> "DEFAULT"
        NM_IMPORTANCE_HIGH -> "HIGH"
        else -> v.toString()
    }

    /**
     * 把本应用自己挂在通知栏里的通知读出来（只读自己家的，不需要通知监听权限）。
     *
     * 这是判断「系统到底把这条通知当成了什么」的唯一可靠证据：category 是不是
     * transport、template 是不是 MediaStyle、extras 里有没有 android.mediaSession。
     * 三者齐了系统才认它是媒体通知，超级岛的自动上岛才有前提。
     */
    fun ownNotifications(ctx: Context): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return emptyList()
        return try {
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.activeNotifications
                .filter { it.packageName == ctx.packageName }
                .map { sbn ->
                    val n = sbn.notification
                    val ex = n.extras ?: Bundle()
                    val chId = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) n.channelId ?: "" else ""
                    val actionCount = n.actions?.size ?: 0
                    mapOf<String, Any?>(
                        "id" to sbn.id,
                        "channelId" to chId,
                        "channelImportance" to importanceLabel(importanceOf(ctx, chId)),
                        "category" to (n.category ?: ""),
                        // Notification.getTemplate() 是 @SystemApi，应用读不到，
                        // 所以按 MediaStyle 的两条实质特征判定：带媒体会话 token + 有通知按钮。
                        "mediaStyle" to (ex.containsKey("android.mediaSession") && actionCount > 0),
                        "actionCount" to actionCount,
                        "ongoing" to ((n.flags and android.app.Notification.FLAG_ONGOING_EVENT) != 0),
                        "foreground" to ((n.flags and android.app.Notification.FLAG_FOREGROUND_SERVICE) != 0),
                        // NotificationCompat.MediaStyle 会把 token 塞进 EXTRA_MEDIA_SESSION。
                        "mediaSession" to ex.containsKey("android.mediaSession"),
                        // 我们自己挂的岛参数：运营商用 miui.focus.param，媒体通知用
                        // miui.focus.param.media（fork 的 audio_service 写入）。
                        "islandParam" to (ex.containsKey("miui.focus.param.media") || ex.containsKey("miui.focus.param")),
                    )
                }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    /**
     * 跳到本应用的通知设置页。
     *
     * Android 13 起通知要运行时授权；用户拒过一次之后系统不再弹窗，只能手动开，
     * 而通知发不出去媒体会话就跟着哑掉，超级岛更无从谈起 —— 所以设置页要能一键跳过去。
     */
    fun openNotificationSettings(ctx: Context) {
        val intents = listOf(
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, ctx.packageName),
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                .setData(Uri.parse("package:" + ctx.packageName)),
        )
        for (intent in intents) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                ctx.startActivity(intent)
                return
            } catch (_: Throwable) {
                // 老 ROM 没有 APP_NOTIFICATION_SETTINGS，退回应用详情页。
            }
        }
    }

    /** audio_service 的服务类名，用来判断它到底有没有起来。 */
    private const val AUDIO_SERVICE_CLASS = "com.ryanheise.audioservice.AudioService"

    /// audio_service 那份本地补丁写通知构建异常用的 prefs 名，两处必须逐字一致。
    private const val SHADOW_PREFS = "gt_island_shadow"

    /**
     * audio_service 的服务在不在跑、在不在前台。
     *
     * 这是「有声音但没通知」最关键的一条判据：audio_service 没起来时，
     * Dart 侧的 just_audio 照样能把声音放出来（那只是个本地播放器），
     * 但媒体会话与前台服务通知一个都不会有 —— 症状正是「在播、通知栏空、
     * 岛不亮」。Android 8 起 getRunningServices 只返回本应用自己的服务，
     * 正好够用，也不需要任何权限。
     *
     * 返回 [是否在跑, 是否前台]。
     */
    private fun audioServiceState(ctx: Context): List<Boolean> {
        return try {
            val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val info = am.getRunningServices(200)
                .firstOrNull { it.service.className == AUDIO_SERVICE_CLASS }
            listOf(info != null, info?.foreground == true)
        } catch (_: Throwable) {
            listOf(false, false)
        }
    }

    /** 给设置页「超级岛」那一栏用的全部诊断字段。 */
    fun diagnose(ctx: Context, playing: Boolean): Map<String, Any?> {
        val protocol = focusProtocolVersion(ctx)
        val supported = isIslandSupported()
        val focus = if (supported) hasFocusPermission(ctx) else false
        val newImp = importanceOf(ctx, MEDIA_CHANNEL_ID)
        val oldImp = importanceOf(ctx, LEGACY_CHANNEL_ID)
        val svc = audioServiceState(ctx)
        return mapOf(
            "audioServiceRunning" to svc[0],
            "audioServiceForeground" to svc[1],
            "dartPlaying" to playing,
            "supported" to supported,
            "protocol" to protocol,
            "focusPermission" to focus,
            "notificationsEnabled" to notificationsEnabled(ctx),
            "channelImportance" to newImp,
            "channelImportanceLabel" to importanceLabel(newImp),
            "legacyImportanceLabel" to importanceLabel(oldImp),
            "osVersionName" to systemString("ro.mi.os.version.name"),
            "miuiVersionName" to systemString("ro.miui.ui.version.name"),
            "brand" to Build.BRAND,
            "model" to Build.MODEL,
            "sdkInt" to Build.VERSION.SDK_INT,
            "notifications" to ownNotifications(ctx),
            // 通知构建失败时的堆栈（audio_service 那份本地补丁落盘的）。
            // 有值就说明通知根本没构建出来 —— 这时看别的字段都没意义。
            "notifError" to runCatching {
                ctx.getSharedPreferences(SHADOW_PREFS, Context.MODE_PRIVATE)
                    .getString("notifError", null)
            }.getOrNull(),
        )
    }
}
