package com.yg.gt_listen

import android.Manifest
import android.content.ClipData
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.content.res.AssetFileDescriptor
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.database.Cursor
import android.provider.OpenableColumns
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioAttributes
import android.media.AudioManager
import android.provider.MediaStore
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.Display
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.Toast
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import android.net.Uri as AndroidUri
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/// 一条待分享文件的原生快照（Dart 侧 name/bytes/mime 的强类型副本）。
private data class ShareItem(val name: String, val bytes: ByteArray, val mime: String?)

// 媒体会话要求宿主 Activity 继承 AudioServiceActivity（而非 FlutterActivity）：
// 它把同一个 FlutterEngine 共享给 AudioService，通知点击、媒体键、耳机线控
// 才能回到正在跑的播放器，而不是另起一个空引擎。
class MainActivity : AudioServiceActivity() {
    private var mirror: LanzouDownload? = null
    private val liquidSfx = LiquidSoundEngine()

    // 120Hz 高刷屏：已选定的物理刷新率与 Flutter SurfaceView 回调注册状态。
    private var highRefreshRateHz: Float = 0f
    private var surfaceCallbackAttached: Boolean = false

    // 主线程减负（Issue #9 Android 部分）：桌面小组件刷新要读封面文件并做位图
    // 圆角绘制，本地音乐扫描要翻 MediaStore —— 两件事都不产出 UI 对象，放在
    // 主线程上只会在切歌/开扫时卡住播放动画。单线程串行，天然避免两次刷新
    // 互相覆盖；结果经 runOnUiThread 回到主线程再 result.success。onDestroy
    // 里 shutdown，Activity 走了就不再有新任务。
    private val backgroundExecutor: ExecutorService = Executors.newSingleThreadExecutor()

    // 外部“用 GT Music 打开 / 分享到 GT Music”的入站文件桥：Dart 侧
    // listen 之前先按 ACTION 读一次 pending，再注册 consumePending；引擎还没
    // 起来时收到的 intent 先攒在这里，不丢。
    private var incomingImportChannel: MethodChannel? = null
    private var incomingImportReady: Boolean = false
    private val pendingImportFiles = mutableListOf<Map<String, Any>>()

    // 原生音效实例按 audio session id 复用。越界/设备异常一律吞掉，绝不让
    // 音效设置把播放页带崩。Equalizer 与 LoudnessEnhancer 在 onDestroy 释放。
    private var audioFxSessionId = 0
    private var equalizer: Equalizer? = null
    private var loudnessEnhancer: LoudnessEnhancer? = null

    // 后台解析直链期间的保活锁：与 AudioService 自己在播放时持有的
    // WakeLock/WifiLock 完全分开。它只覆盖「切歌 → 还没 setAudioSource」
    // 这段解析窗口，且带超时上限，绝不可能跟着一次失败的解析永久泄漏。
    private var resolveWakeLock: PowerManager.WakeLock? = null
    private var resolveWifiLock: WifiManager.WifiLock? = null

    // WifiLock 没有超时 acquire：主线程投递一个兜底释放，确保任何一次
    // 解析异常 / Dart 侧忘记调 releaseResolveLock 都不会让锁永久持有。
    private val mainHandler = Handler(Looper.getMainLooper())
    private val wifiLockReleaseRunnable = Runnable { releaseResolveLock() }

    /// 后台解析窗口加 CPU + Wi-Fi 锁。timeoutMs 夹到 [5s, 120s]，默认 90s；
    /// WakeLock 用超时 acquire 兜底，任何一步失败都静默跳过（锁只是保活，
    /// 拿不到就让解析照常跑，绝不把加载链路带崩）。
    @Synchronized
    private fun acquireResolveLock(timeoutMs: Long = 90_000L) {
        val clamped = timeoutMs.coerceIn(5_000L, 120_000L)
        try {
            if (resolveWakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                val lock = pm?.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "gt_listen:resolve",
                )
                lock?.setReferenceCounted(false)
                resolveWakeLock = lock
            }
            resolveWakeLock?.acquire(clamped)
        } catch (e: Exception) {
            // 省电策略 / ROM 拒绝 WakeLock：忽略。
        }
        try {
            if (resolveWifiLock == null) {
                val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    @Suppress("DEPRECATION")
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                val lock = wifi?.createWifiLock(type, "gt_listen:resolve")
                lock?.setReferenceCounted(false)
                resolveWifiLock = lock
            }
            if (resolveWifiLock?.isHeld == false) resolveWifiLock?.acquire()
        } catch (e: Exception) {
            // 无 Wi-Fi 权限 / 服务不可用：忽略，蜂窝网络下本来也不需要。
        }
        if (resolveWifiLock?.isHeld == true) {
            mainHandler.removeCallbacks(wifiLockReleaseRunnable)
            mainHandler.postDelayed(wifiLockReleaseRunnable, clamped)
        }
    }

    /// 释放后台解析锁。非引用计数，重复调用安全；任何一步失败都吞掉。
    @Synchronized
    private fun releaseResolveLock() {
        mainHandler.removeCallbacks(wifiLockReleaseRunnable)
        try {
            resolveWakeLock?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
        }
        try {
            resolveWifiLock?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
        }
    }

    // 系统媒体音量：播放页那条音量条读写 STREAM_MUSIC，实体音量键的变化再推回
    // Flutter，两边双向同步。
    private val audioManager: AudioManager by lazy {
        getSystemService(Context.AUDIO_SERVICE) as AudioManager
    }

    // EventChannel 的出口：有监听者时才有值可推。onCancel / onDestroy 把它置空
    // 并注销 receiver，避免 Flutter 侧已经不要了、系统广播还挂在 Activity 上。
    private var volumeSink: EventChannel.EventSink? = null
    private var volumeReceiverRegistered = false

    // 音频输出设备：EventChannel 的出口 + AudioDeviceCallback 的注册状态。
    // onCancel / onDestroy 里必须注销 callback，否则 Activity 销毁后系统还
    // 握着这份 Dart 侧监听器。
    private var audioOutputSink: EventChannel.EventSink? = null
    private var audioDeviceCallbackRegistered = false

    private val audioDeviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<AudioDeviceInfo>) {
            pushAudioOutputDevices()
        }

        override fun onAudioDevicesRemoved(removedDevices: Array<AudioDeviceInfo>) {
            pushAudioOutputDevices()
        }
    }

    private val volumeReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val action = intent?.action ?: return
            when (action) {
                // 媒体音量变化。广播本身不带值（各 ROM 的 extra 也不统一），
                // 收到就回读一次当前档位。
                VOLUME_CHANGED_ACTION -> pushMediaVolume()
                // 「任意 stream 的音量变了」这条会连铃声/通话音量一起发：只听
                // 媒体流，别的 stream 不该动播放页那条轨道。
                STREAM_VOLUME_CHANGED_ACTION -> {
                    val stream = intent.getIntExtra(EXTRA_VOLUME_STREAM_TYPE, -1)
                    if (stream == AudioManager.STREAM_MUSIC) pushMediaVolume()
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // 必须早于 AudioService 第一次建通知通道：Android 的 NotificationChannel
        // 只在首次创建时确定 importance，之后应用再传不同等级一律无效。
        MiuiIsland.ensureMediaChannel(applicationContext)
        super.onCreate(savedInstanceState)
        requestHighRefreshRate()
        requestStartupPermissions()
        // launchMode=singleTop，冷启动由这里接；热启动走 onNewIntent。
        handleIncomingImportIntent(intent)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        requestHighRefreshRate()
    }

    override fun onResume() {
        super.onResume()
        requestHighRefreshRate()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) requestHighRefreshRate()
    }

    /// 从 decorView 递归找到 Flutter 渲染用的 SurfaceView。
    private fun findSurfaceView(view: View?): SurfaceView? {
        if (view == null) return null
        if (view is SurfaceView) return view
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                val found = findSurfaceView(view.getChildAt(i))
                if (found != null) return found
            }
        }
        return null
    }

    /// Android 11+ 直接给 Surface 指定帧率，避免 ROM 把 Flutter SurfaceView 锁在 60Hz。
    private fun applySurfaceFrameRate(surface: Surface?, hz: Float) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R ||
            surface == null || !surface.isValid || hz <= 0f
        ) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                surface.setFrameRate(
                    hz,
                    Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                    Surface.CHANGE_FRAME_RATE_ONLY_IF_SEAMLESS,
                )
            } else {
                @Suppress("DEPRECATION")
                surface.setFrameRate(hz, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
            }
        } catch (_: Throwable) {
            // 某些设备/ROM 拒绝切换，保持系统默认帧率即可。
        }
    }

    /// 主动向系统申请当前分辨率下的最高刷新率（120Hz / 144Hz），避免国产 ROM
    /// 将未显式声明高刷模式的 Flutter Surface 默认限制在 60Hz。
    private fun requestHighRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            val currentDisplay: Display? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay
            }
            val activeMode = currentDisplay?.mode ?: return
            val activeW = minOf(activeMode.physicalWidth, activeMode.physicalHeight)
            val activeH = maxOf(activeMode.physicalWidth, activeMode.physicalHeight)
            val bestMode = currentDisplay.supportedModes
                .filter {
                    // 顺序无关地匹配物理尺寸，兼容旋转/overscan 导致的宽高互换。
                    minOf(it.physicalWidth, it.physicalHeight) == activeW &&
                        maxOf(it.physicalWidth, it.physicalHeight) == activeH
                }
                .maxByOrNull { it.refreshRate }
                ?: return
            val attrs = window.attributes
            if (attrs.preferredDisplayModeId != bestMode.modeId ||
                attrs.preferredRefreshRate != bestMode.refreshRate
            ) {
                attrs.preferredDisplayModeId = bestMode.modeId
                attrs.preferredRefreshRate = bestMode.refreshRate
                window.attributes = attrs
            }
            highRefreshRateHz = bestMode.refreshRate
            val sv = findSurfaceView(window?.decorView)
            if (sv != null) {
                applySurfaceFrameRate(sv.holder?.surface, highRefreshRateHz)
                if (!surfaceCallbackAttached) {
                    surfaceCallbackAttached = true
                    sv.holder?.addCallback(object : SurfaceHolder.Callback {
                        override fun surfaceCreated(holder: SurfaceHolder) {
                            applySurfaceFrameRate(holder.surface, highRefreshRateHz)
                        }

                        override fun surfaceChanged(
                            holder: SurfaceHolder,
                            format: Int,
                            width: Int,
                            height: Int,
                        ) {
                            applySurfaceFrameRate(holder.surface, highRefreshRateHz)
                        }

                        override fun surfaceDestroyed(holder: SurfaceHolder) {}
                    })
                }
            }
        } catch (_: Throwable) {
            // 某些定制系统或分屏/副屏场景可能拒绝切换模式，保持系统默认刷新率即可。
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingImportIntent(intent)
    }

    private fun audioReadPermission(): String = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        Manifest.permission.READ_MEDIA_AUDIO
    } else {
        Manifest.permission.READ_EXTERNAL_STORAGE
    }

    private fun hasAudioReadPermission(): Boolean = try {
        checkSelfPermission(audioReadPermission()) == PackageManager.PERMISSION_GRANTED
    } catch (e: Exception) {
        false
    }

    private fun requestAudioReadPermissionIfNeeded() {
        if (hasAudioReadPermission()) return
        try {
            requestPermissions(arrayOf(audioReadPermission()), 1002)
        } catch (e: Exception) {
            // 权限弹窗失败只是让扫描返回 permissionDenied，不能让启动崩溃。
        }
    }

    /// 冷启动时把通知权限与音频读取权限合并成一次 requestPermissions，
    /// 避免连续两次弹窗被 Android 静默丢弃第二个。
    private fun requestStartupPermissions() {
        val missing = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            missing.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        if (!hasAudioReadPermission()) {
            missing.add(audioReadPermission())
        }
        if (missing.isEmpty()) return
        try {
            requestPermissions(missing.toTypedArray(), 1001)
        } catch (e: Exception) {
            // 权限弹窗失败不能让启动崩溃。
        }
    }

    /// 当前活跃网络的传输类型：wifi / cellular / other。
    /// 用 NetworkCapabilities（API 21+）而不是旧的 NetworkInfo —— 后者从
    /// Android 10 起被废弃，在多网络并存的机型上还会给出过时的结果。
    private fun currentNetworkTransport(): String = try {
        val connectivity = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        val network = connectivity?.activeNetwork
        val capabilities = if (network != null) {
            connectivity?.getNetworkCapabilities(network)
        } else {
            null
        }
        when {
            capabilities == null -> "other"
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            else -> "other"
        }
    } catch (e: Exception) {
        "other"
    }

    /// 后台播放诊断：网络可达性 + 电池优化/省电/后台流量状态。
    /// 全部只读系统服务，任何一项拿不到都按「未知但安全」的默认值返回，
    /// 不抛异常 —— 诊断失败绝不能影响解析/播放。
    private fun backgroundStatus(): Map<String, Any> {
        val connectivity = try {
            getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        } catch (e: Exception) {
            null
        }
        val network = try { connectivity?.activeNetwork } catch (e: Exception) { null }
        val caps = if (network != null) {
            try { connectivity?.getNetworkCapabilities(network) } catch (e: Exception) { null }
        } else {
            null
        }
        val pm = try {
            getSystemService(Context.POWER_SERVICE) as? PowerManager
        } catch (e: Exception) {
            null
        }
        val ignored = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && pm != null) {
            try { pm.isIgnoringBatteryOptimizations(packageName) } catch (e: Exception) { false }
        } else {
            true
        }
        val powerSave = if (pm != null) {
            try { pm.isPowerSaveMode } catch (e: Exception) { false }
        } else {
            false
        }
        val restrictBackground = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && connectivity != null) {
            when (connectivity.restrictBackgroundStatus) {
                ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED -> "enabled"
                ConnectivityManager.RESTRICT_BACKGROUND_STATUS_WHITELISTED -> "whitelisted"
                else -> "disabled"
            }
        } else {
            "disabled"
        }
        return mapOf(
            "transport" to currentNetworkTransport(),
            "hasInternet" to (caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true),
            "validated" to (caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true),
            "batteryOptimizationIgnored" to ignored,
            "powerSaveMode" to powerSave,
            "restrictBackgroundStatus" to restrictBackground,
        )
    }

    /// 拉起系统「忽略电池优化」授权页；先定位到本应用，失败再退回总列表。
    private fun requestIgnoreBatteryOptimizations(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        try {
            startActivity(
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    AndroidUri.parse("package:$packageName"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            return true
        } catch (e: Exception) {
            // 部分 ROM 砍掉了这个入口：退回总设置列表，用户还能自己找。
            try {
                startActivity(
                    Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                return true
            } catch (e2: Exception) {
                return false
            }
        }
    }

    private fun queryMediaStore(): List<Map<String, Any>> {
        val rows = mutableListOf<Map<String, Any>>()
        if (!hasAudioReadPermission()) return rows
        val uri = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val projection = arrayOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.DATE_ADDED,
            MediaStore.Audio.Media.MIME_TYPE,
        )
        val selection = "${MediaStore.Audio.Media.IS_MUSIC} != 0 AND ${MediaStore.Audio.Media.DURATION} >= 5000"
        var cursor: Cursor? = null
        try {
            cursor = contentResolver.query(uri, projection, selection, null, "${MediaStore.Audio.Media.DATE_ADDED} DESC")
                ?: return rows
            val idCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
            val titleCol = cursor.getColumnIndex(MediaStore.Audio.Media.TITLE)
            val artistCol = cursor.getColumnIndex(MediaStore.Audio.Media.ARTIST)
            val albumCol = cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM)
            val durationCol = cursor.getColumnIndex(MediaStore.Audio.Media.DURATION)
            val sizeCol = cursor.getColumnIndex(MediaStore.Audio.Media.SIZE)
            val dateCol = cursor.getColumnIndex(MediaStore.Audio.Media.DATE_ADDED)
            val mimeCol = cursor.getColumnIndex(MediaStore.Audio.Media.MIME_TYPE)
            while (cursor.moveToNext()) {
                val id = cursor.getLong(idCol)
                val itemUri = AndroidUri.withAppendedPath(uri, id.toString()).toString()
                rows += mapOf(
                    "id" to id.toString(),
                    "uri" to itemUri,
                    "title" to (if (titleCol >= 0) cursor.getString(titleCol) ?: "" else ""),
                    "artist" to (if (artistCol >= 0) cursor.getString(artistCol) ?: "" else ""),
                    "album" to (if (albumCol >= 0) cursor.getString(albumCol) ?: "" else ""),
                    "durationSec" to ((if (durationCol >= 0) cursor.getLong(durationCol) else 0L) / 1000L),
                    "sizeBytes" to (if (sizeCol >= 0) cursor.getLong(sizeCol) else 0L),
                    "dateAddedMs" to ((if (dateCol >= 0) cursor.getLong(dateCol) else 0L) * 1000L),
                    "mimeType" to (if (mimeCol >= 0) cursor.getString(mimeCol) ?: "" else ""),
                )
            }
        } catch (e: Exception) {
            // MediaStore 被 ROM 限制 / 查询抛错时给空表，不让扫描把 App 带崩。
        } finally {
            try { cursor?.close() } catch (e: Exception) {}
        }
        return rows
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 入站导入：Dart 侧先 consumePending 拿到冷启动期间攒下的文件，
        // 之后原生侧才向 onFiles 推。重复调用只 drain 一次，绝不重复导入。
        incomingImportChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            INCOMING_IMPORT_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumePending" -> {
                        incomingImportReady = true
                        val copy = pendingImportFiles.toList()
                        pendingImportFiles.clear()
                        result.success(copy)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        val widgetChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            HOME_WIDGET_CHANNEL,
        )
        widgetChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    // 参数在主线程读出来（MethodCall 不跨线程），随后整段落盘/
                    // 绘图交给后台线程，完成后再把结果送回主线程。
                    val title = call.argument<String>("title") ?: ""
                    val artist = call.argument<String>("artist") ?: ""
                    val playing = call.argument<Boolean>("playing") ?: false
                    val accentColor = (call.argument<Number>("accentColor") ?: 0).toInt()
                    val coverPath = call.argument<String>("coverPath") ?: ""
                    val hasTrack = call.argument<Boolean>("hasTrack") ?: false
                    try {
                        // 与 onUpdate 共用 MusicAppWidgetProvider 内部那条串行线程，
                        // 消除两个 executor 并发刷新同一批 widget 的竞态。
                        MusicAppWidgetProvider.enqueueUpdate(
                            applicationContext,
                            title,
                            artist,
                            playing,
                            accentColor,
                            coverPath,
                            hasTrack,
                            onSuccess = { runOnUiThread { result.success(true) } },
                            onError = { e ->
                                runOnUiThread {
                                    result.error("widget_update_failed", e.message, null)
                                }
                            },
                        )
                    } catch (e: Exception) {
                        // 线程池已 shutdown（Activity 正在销毁）：如实回报失败。
                        result.error("widget_update_failed", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MusicAppWidgetProvider.actionListener = { action ->
            try {
                widgetChannel.invokeMethod("action", action)
            } catch (e: Exception) {
                // 引擎已经不在了：小组件那边会自动回落媒体键。
            }
        }
        // 网络类型探测：移动网络省流音质用。只读当前活跃网络的 transport，
        // 全部 try/catch —— 探测失败不该把播放链路带崩（Dart 侧也会回退 Wi-Fi）。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NETWORK_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "transport" -> result.success(currentNetworkTransport())
                    "backgroundStatus" -> result.success(backgroundStatus())
                    "requestIgnoreBatteryOptimizations" ->
                        result.success(requestIgnoreBatteryOptimizations())
                    "acquireResolveLock" -> {
                        val timeoutMs = (call.argument<Number>("timeoutMs") ?: 90_000L).toLong()
                        acquireResolveLock(timeoutMs)
                        result.success(true)
                    }
                    "releaseResolveLock" -> {
                        releaseResolveLock()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LOCAL_MUSIC_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scan" -> {
                        if (!hasAudioReadPermission()) {
                            requestAudioReadPermissionIfNeeded()
                            result.success(
                                mapOf(
                                    "permissionDenied" to true,
                                    "tracks" to emptyList<Map<String, Any>>(),
                                )
                            )
                        } else {
                            // MediaStore 查询可能跨上万行：别堵主线程，查完再回。
                            try {
                                backgroundExecutor.execute {
                                    val payload = try {
                                        mapOf(
                                            "permissionDenied" to false,
                                            "tracks" to queryMediaStore(),
                                        )
                                    } catch (e: Exception) {
                                        mapOf(
                                            "permissionDenied" to false,
                                            "tracks" to emptyList<Map<String, Any>>(),
                                            "error" to (e.message ?: "扫描失败"),
                                        )
                                    }
                                    runOnUiThread { result.success(payload) }
                                }
                            } catch (e: Exception) {
                                result.success(
                                    mapOf(
                                        "permissionDenied" to false,
                                        "tracks" to emptyList<Map<String, Any>>(),
                                        "error" to (e.message ?: "扫描失败"),
                                    )
                                )
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ISLAND_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "diagnose" -> {
                        // diagnose 内部会跨进程 contentResolver.call + getRunningServices(200)，
                        // 放主线程会直接卡住切歌动画；结果回主线程再交给 MethodChannel。
                        val playing = call.argument<Boolean>("playing") ?: false
                        try {
                            backgroundExecutor.execute {
                                try {
                                    val diagnosis = MiuiIsland.diagnose(applicationContext, playing)
                                    runOnUiThread { result.success(diagnosis) }
                                } catch (e: Throwable) {
                                    runOnUiThread {
                                        result.error("DIAGNOSE_FAILED", e.message, null)
                                    }
                                }
                            }
                        } catch (e: Exception) {
                            // onDestroy 里线程池已 shutdown：如实回报失败，别让通道抛异常。
                            result.error("DIAGNOSE_FAILED", e.message, null)
                        }
                    }
                    "openNotificationSettings" -> {
                        MiuiIsland.openNotificationSettings(applicationContext)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        // 下载进度通知：整本 / 单集下载都要在应用外看得到。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DOWNLOAD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "progress" -> {
                        MiuiIsland.showDownload(
                            applicationContext,
                            call.argument<String>("text") ?: "",
                            (call.argument<Number>("percent") ?: 0).toInt(),
                            call.argument<Boolean>("indeterminate") ?: false,
                        )
                        result.success(true)
                    }
                    "done" -> {
                        MiuiIsland.showDownloadDone(
                            applicationContext,
                            call.argument<String>("text") ?: "",
                        )
                        result.success(true)
                    }
                    "clear" -> {
                        MiuiIsland.clearDownload(applicationContext)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        // 登录态加密：密钥在 AndroidKeyStore 里，Dart 侧只经手明文/密文。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SECRET_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "encrypt" -> {
                        val plain = call.argument<String>("plain") ?: ""
                        try {
                            backgroundExecutor.execute {
                                try {
                                    val blob = SecretBox.encrypt(plain)
                                    runOnUiThread { result.success(blob) }
                                } catch (e: Exception) {
                                    runOnUiThread {
                                        result.error("encrypt_failed", e.message, null)
                                    }
                                }
                            }
                        } catch (e: Exception) {
                            // onDestroy 里线程池已 shutdown：如实回报失败，别让通道抛异常。
                            result.error("encrypt_failed", e.message, null)
                        }
                    }
                    "decrypt" -> {
                        val blob = call.argument<String>("blob") ?: ""
                        try {
                            backgroundExecutor.execute {
                                try {
                                    val plain = SecretBox.decrypt(blob)
                                    runOnUiThread { result.success(plain) }
                                } catch (e: Exception) {
                                    runOnUiThread {
                                        result.error("decrypt_failed", e.message, null)
                                    }
                                }
                            }
                        } catch (e: Exception) {
                            // 线程池已 shutdown：直接回报，不走 UI 回调。
                            result.error("decrypt_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // 液体主题切换同步提示音：独立 AudioTrack 通道，不触碰媒体焦点和通知栏。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LIQUID_SFX_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "unlock" -> result.success(liquidSfx.unlock())
                    "playOneShot" -> {
                        val pcm = call.argument<ByteArray>("pcm") ?: ByteArray(0)
                        val sr = (call.argument<Number>("sampleRate") ?: 22050).toInt()
                        val vol = (call.argument<Number>("volume") ?: 0.65).toFloat()
                        liquidSfx.playOneShot(pcm, sr, vol)
                        result.success(true)
                    }
                    "startFlow" -> {
                        val pcm = call.argument<ByteArray>("pcm") ?: ByteArray(0)
                        val sr = (call.argument<Number>("sampleRate") ?: 22050).toInt()
                        val vol = (call.argument<Number>("volume") ?: 0.65).toFloat()
                        liquidSfx.startFlow(pcm, sr, vol)
                        result.success(true)
                    }
                    "updateFlow" -> {
                        val vol = (call.argument<Number>("volume") ?: 0.65).toFloat()
                        liquidSfx.updateFlow(vol)
                        result.success(true)
                    }
                    "stopFlow" -> {
                        val fadeOut = call.argument<Boolean>("fadeOut") ?: true
                        liquidSfx.stopFlow(fadeOut)
                        result.success(true)
                    }
                    "stopAll" -> {
                        liquidSfx.stopAll()
                        result.success(true)
                    }
                    "dispose" -> {
                        liquidSfx.stopAll()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        // 系统媒体音量：读 / 写 / 监听 STREAM_MUSIC。播放页那条无拇指音量条
        // 走这里，而不是去衰减播放器自己的音量 —— Android 上用户按的是实体
        // 音量键，两条路必须是同一个值。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VOLUME_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getVolume" -> result.success(currentMediaVolume())
                    "setVolume" -> {
                        val v = (call.argument<Number>("volume") ?: 1.0)
                            .toDouble()
                            .coerceIn(0.0, 1.0)
                        result.success(applyMediaVolume(v))
                    }
                    else -> result.notImplemented()
                }
            }
        // 原生 EQ / Sound Check：只在调用方给出有效 audio session id（> 0）时
        // 创建 AudioEffect，所有 audiofx 调用都包在 try/catch(Throwable) 里。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_FX_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "applyEq" -> {
                        val sid = (call.argument<Number>("sessionId") ?: 0).toInt()
                        val bands = call.argument<List<Number>>("bands") ?: emptyList()
                        // 预设 id 里 "off" 表示用户关掉了 EQ。以前这里只读 bands，
                        // 于是选「关闭」时仍然把 5 段全设成 0 dB 并 eq.enabled = true，
                        // 效果器一直挂在音频链路上（部分 ROM 会因此变闷/变小声）。
                        val preset = call.argument<String>("preset") ?: "off"
                        val enabled = call.argument<Boolean>("enabled")
                        result.success(applyEq(sid, bands, preset, enabled))
                    }
                    "applySoundCheck" -> {
                        val sid = (call.argument<Number>("sessionId") ?: 0).toInt()
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        result.success(applySoundCheck(sid, enabled))
                    }
                    else -> result.notImplemented()
                }
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, VOLUME_EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    volumeSink = events
                    registerVolumeReceiver()
                    // 先推一次当前值：Flutter 侧挂上就能对齐，不用再多打一次
                    // getVolume（也避开了两帧之间档位已经变了的窗口）。
                    events?.success(currentMediaVolume())
                }

                override fun onCancel(arguments: Any?) {
                    // 页面关掉 / 桥 dispose：立刻注销 receiver，别留到 Activity 销毁。
                    volumeSink = null
                    unregisterVolumeReceiver()
                }
            })
        // 音频输出设备（Android 版 AirPlay）：列举已连接设备、唤起系统输出面板、
        // 尝试切换设备；热插拔经 AudioDeviceCallback 实时推给 Dart。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_OUTPUT_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "listDevices" -> result.success(listAudioOutputDevices())
                    "openSystemPicker" -> result.success(openSystemOutputPicker())
                    "selectDevice" -> {
                        val deviceId = call.argument<String>("deviceId") ?: ""
                        result.success(selectAudioOutputDevice(deviceId))
                    }
                    else -> result.notImplemented()
                }
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_OUTPUT_EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    audioOutputSink = events
                    registerAudioDeviceCallback()
                    events?.success(listAudioOutputDevices())
                }

                override fun onCancel(arguments: Any?) {
                    audioOutputSink = null
                    unregisterAudioDeviceCallback()
                }
            })
        // 应用内更新：下载目录、安装未知应用授权、拉起系统安装器、打开浏览器。
        // 每条都只在用户主动点「检查更新 / 下载并安装」之后发生，失败以字符串
        // 回给 Dart 侧展示，绝不让 Activity 崩掉。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APP_UPDATE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Dart 侧的下载落地目录：cacheDir/updates（FileProvider 的
                    // <cache-path> 已经覆盖它的全部内容）。
                    "cacheDir" -> result.success(updatesDir().absolutePath)
                    "resolveLanzou" -> {
                        mirror?.cancel()
                        val task = LanzouDownload(this, result)
                        mirror = task
                        task.start(call.argument<String>("url").orEmpty(),
                            call.argument<String>("code").orEmpty())
                    }
                    "cancelLanzou" -> {
                        mirror?.cancel()
                        result.success(null)
                    }
                    // Android 8.0 起「安装未知应用」是按应用授权的开关。
                    "canInstallPackages" -> result.success(canInstallPackages())
                    "openInstallPermissionSettings" ->
                        result.success(openInstallPermissionSettings())
                    "installApk" ->
                        result.success(installApk(call.argument<String>("path") ?: ""))
                    "openUrl" ->
                        result.success(openUrl(call.argument<String>("url") ?: ""))
                    // 系统代理：Dart 侧据此给 HttpClient 配 findProxy，绕开部分
                    // 网络的 GitHub 限流 / TLS 拦截。无代理返回空串。
                    "systemProxy" -> result.success(readSystemHttpProxy())
                    else -> result.notImplemented()
                }
            }
        // 歌词海报系统分享：把 PNG 写进 MediaStore.Pictures/GTListen 拿到 content://
        // URI 再起 ACTION_SEND chooser。整条链路吞掉所有异常，失败只返回 false，
        // Dart 侧据此回落到「写临时目录 + toast」，绝不把 App 带崩。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareImage" -> {
                        // 参数在主线程读出来（MethodCall 不跨线程）；磁盘/MediaStore
                        // 写入放后台线程，拿到 Uri 后回主线程起 chooser 并回报结果。
                        val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                        val title = call.argument<String>("title") ?: "gt_music"
                        val text = call.argument<String>("text") ?: ""
                        try {
                            backgroundExecutor.execute {
                                val uri = writePngToMediaStore(bytes)
                                runOnUiThread {
                                    if (uri == null) {
                                        result.success(false)
                                    } else {
                                        try {
                                            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                                                type = "image/png"
                                                putExtra(Intent.EXTRA_STREAM, uri)
                                                putExtra(Intent.EXTRA_TEXT, text)
                                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                            }
                                            startActivity(Intent.createChooser(sendIntent, title))
                                            result.success(true)
                                        } catch (e: Exception) {
                                            result.success(false)
                                        }
                                    }
                                }
                            }
                        } catch (e: Exception) {
                            // 线程池已 shutdown（Activity 正在销毁）：如实回报失败。
                            result.success(false)
                        }
                    }
                    "saveImage" -> {
                        val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                        try {
                            backgroundExecutor.execute {
                                val uri = writePngToMediaStore(bytes)
                                runOnUiThread {
                                    result.success(uri != null)
                                }
                            }
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "shareText" -> {
                        val title = call.argument<String>("title") ?: "gt_music"
                        val text = call.argument<String>("text") ?: ""
                        if (text.isBlank()) {
                            result.success(false)
                        } else {
                            try {
                                val sendIntent = Intent(Intent.ACTION_SEND).apply {
                                    type = "text/plain"
                                    putExtra(Intent.EXTRA_SUBJECT, title)
                                    putExtra(Intent.EXTRA_TEXT, text)
                                }
                                startActivity(Intent.createChooser(sendIntent, title))
                                result.success(true)
                            } catch (e: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    "shareFiles" -> {
                        // 参数只在这里（主线程）读；MethodCall 不能跨线程使用。
                        @Suppress("UNCHECKED_CAST")
                        val rawFiles = (call.arguments as? Map<*, *>)?.get("files") as? List<Map<*, *>>
                            ?: emptyList()
                        val title = call.argument<String>("title") ?: "gt_music"
                        val text = call.argument<String>("text") ?: ""
                        if (rawFiles.isEmpty()) {
                            result.success(false)
                        } else {
                            // 每个条目按 Dart 侧约定取 name/bytes/mime，先拷成强类型快照：
                            // 后台线程不再碰 MethodCall，也不必重复做 unchecked cast。
                            val files = rawFiles.mapNotNull { raw ->
                                val bytes = raw["bytes"] as? ByteArray ?: return@mapNotNull null
                                val name = (raw["name"] as? String)?.ifBlank { null } ?: return@mapNotNull null
                                ShareItem(name, bytes, raw["mime"] as? String)
                            }
                            try {
                                backgroundExecutor.execute {
                                    val uris = writeShareFiles(files)
                                    runOnUiThread {
                                        if (uris.isEmpty()) {
                                            result.success(false)
                                            return@runOnUiThread
                                        }
                                        try {
                                            // Android 10+ 只给 ClipData 里的 URI 授权：
                                            // 多文件分享必须把每个 URI 都塞进 ClipData，
                                            // 否则接收方只能读第一个，其余全是 SecurityException。
                                            val sendIntent = if (uris.size == 1) {
                                                Intent(Intent.ACTION_SEND).apply {
                                                    type = files[0].mime?.takeIf { it.isNotBlank() } ?: "*/*"
                                                    putExtra(Intent.EXTRA_STREAM, uris[0])
                                                    clipData = ClipData.newUri(contentResolver, title, uris[0])
                                                }
                                            } else {
                                                Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                                                    type = "*/*"
                                                    putParcelableArrayListExtra(
                                                        Intent.EXTRA_STREAM,
                                                        ArrayList(uris),
                                                    )
                                                    val clip = ClipData.newUri(contentResolver, title, uris[0])
                                                    for (i in 1 until uris.size) {
                                                        clip.addItem(ClipData.Item(uris[i]))
                                                    }
                                                    clipData = clip
                                                }
                                            }
                                            if (text.isNotBlank()) {
                                                sendIntent.putExtra(Intent.EXTRA_TEXT, text)
                                            }
                                            sendIntent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                            startActivity(Intent.createChooser(sendIntent, title))
                                            result.success(true)
                                        } catch (e: Exception) {
                                            result.success(false)
                                        }
                                    }
                                }
                            } catch (e: Exception) {
                                // 线程池已 shutdown（Activity 正在销毁）：如实回报失败。
                                result.success(false)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // ── 多文件分享 / 外部文件导入 ───────────────────────────────────────────

    /// 把待分享文件写到 cacheDir/shared_sources，返回可供 FileProvider 分享的
    /// content:// URI。文件名按分量防路径穿越，重名自动加 -2/-3 后缀；整段吞
    /// 异常，任一文件写失败即整体失败（调用方回 false 给 Dart 侧回落）。
    private fun writeShareFiles(files: List<ShareItem>): List<AndroidUri> {
        val dir = File(cacheDir, "shared_sources")
        try {
            if (dir.exists()) {
                dir.listFiles()?.forEach { runCatching { if (it.isFile) it.delete() } }
            }
            if (!dir.exists() && !dir.mkdirs()) return emptyList()
        } catch (e: Exception) {
            return emptyList()
        }
        val uris = mutableListOf<AndroidUri>()
        val used = mutableSetOf<String>()
        for (file in files) {
            val safe = sanitizeFileName(file.name)
            var candidate = safe
            var suffix = 2
            while (!used.add(candidate)) {
                val dot = safe.lastIndexOf('.')
                candidate = if (dot > 0) {
                    "${safe.substring(0, dot)}-$suffix${safe.substring(dot)}"
                } else {
                    "$safe-$suffix"
                }
                suffix++
            }
            val out = File(dir, candidate)
            try {
                out.outputStream().use { it.write(file.bytes) }
                uris += androidx.core.content.FileProvider.getUriForFile(
                    this, "$packageName.fileprovider", out
                )
            } catch (e: Exception) {
                return emptyList()
            }
        }
        return uris
    }

    /// 文件名防穿越：剥掉目录分量，空白/纯 "." ".." 回落到通用名，剩余
    /// 控制字符也剔掉，绝不让外部传入的 name 写到 cache 目录之外。
    private fun sanitizeFileName(raw: String): String {
        var name = raw.trim()
        // 不能只去目录前缀：WeChat 等来源会把 "../x.js" 整个塞进 DISPLAY_NAME，
        // Android 的 File(dir, "../x.js") 会照着 .. 往上跳。先按分隔符切成
        // 分量，逐个丢掉 "." / ".."，最后只保留最后一段正常文件名。
        name = name.split('/', '\\')
            .filter { it.isNotBlank() && it != "." && it != ".." }
            .lastOrNull() ?: ""
        name = name.replace(Regex("[\\u0000-\\u001F\\u007F]"), "")
        if (name.isBlank() || name == "." || name == "..") name = "shared_file"
        return name.take(120)
    }

    /// 冷/热启动接到的 VIEW / SEND / SEND_MULTIPLE intent：先在这里同步收集
    /// URI（intent 不能跨线程），标记 consumed 防 onNewIntent 重复导入；真正
    /// 的 I/O 丢到 backgroundExecutor，不堵首帧。
    private fun handleIncomingImportIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action ?: return
        if (action != Intent.ACTION_VIEW &&
            action != Intent.ACTION_SEND &&
            action != Intent.ACTION_SEND_MULTIPLE
        ) return
        if (intent.getBooleanExtra(IMPORT_CONSUMED_EXTRA, false)) return
        try {
            intent.putExtra(IMPORT_CONSUMED_EXTRA, true)
        } catch (e: Exception) {
            return
        }
        val uris = mutableListOf<AndroidUri>()
        try {
            when (action) {
                Intent.ACTION_VIEW -> intent.data?.let { uris += it }
                Intent.ACTION_SEND -> {
                    val uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(Intent.EXTRA_STREAM, AndroidUri::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(Intent.EXTRA_STREAM)
                    }
                    uri?.let { uris += it }
                }
                Intent.ACTION_SEND_MULTIPLE -> {
                    val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, AndroidUri::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                    }
                    if (list != null) uris += list
                }
            }
        } catch (e: Exception) {
            return // 畸形 extras 直接丢弃，绝不让启动崩掉。
        }
        // 只接本地内容：http(s) 交给浏览器，别在这里乱下载。
        val localUris = uris.filter { uri ->
            val scheme = try { uri.scheme } catch (e: Exception) { null }
            // 只认小写 content/file；"FILE"/"Content" 之类混合大小写来自
            // 不规范的 intent，交给系统处理，别在这里误读本地文件。
            scheme == "content" || scheme == "file"
        }
        if (localUris.isEmpty()) return
        try {
            backgroundExecutor.execute {
                val items = localUris.mapNotNull { readIncomingFile(it) }
                runOnUiThread { deliverIncomingFiles(items) }
            }
        } catch (e: Exception) {
            // 线程池已 shutdown（Activity 正在销毁）：静默丢弃。
        }
    }

    /// 读取单个 URI：文件名走 OpenableColumns.DISPLAY_NAME，失败再退回
    /// lastPathSegment / "shared_file"。按 32KB 分块读，最多读满 cap（8MB+
    /// 1KB）：超限时不额外把这 8MB 塞进 Dart，只回一个超限标记，让 Dart 侧
    /// 直接报干净的大小限制提示，而不是在这边 OOM 或者读爆内存。
    private fun readIncomingFile(uri: AndroidUri): Map<String, Any>? {
        var name = "shared_file"
        var fd: AssetFileDescriptor? = null
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0 && cursor.moveToFirst()) {
                    name = cursor.getString(idx)?.takeIf { it.isNotBlank() } ?: name
                }
            }
        } catch (e: Exception) {
            // 撤销授权 / 畸形 URI：下面继续用 lastPathSegment 兜底。
        }
        if (name == "shared_file") {
            name = try {
                uri.lastPathSegment?.takeIf { it.isNotBlank() } ?: "shared_file"
            } catch (e: Exception) {
                "shared_file"
            }
        }
        name = sanitizeFileName(name)
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(32 * 1024)
        var total = 0
        var overLimit = false
        // file:// 和部分 ROM 的 content provider 不支持 openAssetFileDescriptor，
        // 拿不到就退回 openInputStream，两者都失败才放弃这个 URI。
        try {
            fd = contentResolver.openAssetFileDescriptor(uri, "r")
        } catch (e: Exception) {
            fd = null
        }
        try {
            val input = fd?.createInputStream()
                ?: contentResolver.openInputStream(uri)
                ?: return null
            input.use { stream ->
                while (true) {
                    val room = MAX_INCOMING_IMPORT_BYTES - total
                    if (room <= 0) {
                        // 精确判断是否真的超过上限：再读一个字节即可，
                        // 恰好等于上限时不应误报超限。
                        if (stream.read() != -1) overLimit = true
                        break
                    }
                    val read = stream.read(buffer, 0, minOf(buffer.size, room))
                    if (read < 0) break
                    if (read > 0) {
                        out.write(buffer, 0, read)
                        total += read
                    }
                }
            }
        } catch (e: Exception) {
            return null
        } finally {
            try { fd?.close() } catch (e: Exception) {}
        }
        val map = mutableMapOf<String, Any>(
            "name" to name,
            "bytes" to out.toByteArray(),
            "size" to total,
        )
        if (overLimit) map["oversized"] = true
        return map
    }

    /// 引擎就绪就立刻推 onFiles；否则攒着，等 Dart 调 consumePending 来取。
    private fun deliverIncomingFiles(items: List<Map<String, Any>>) {
        if (items.isEmpty()) return
        val channel = incomingImportChannel
        if (incomingImportReady && channel != null) {
            try {
                channel.invokeMethod("onFiles", items)
            } catch (e: Exception) {
                // 引擎已经不在了：转存待下次 consumePending。
                pendingImportFiles.addAll(items)
            }
        } else {
            pendingImportFiles.addAll(items)
        }
    }

    // ── 应用内更新（GitHub Releases → APK → 系统安装器）────────────────────

    /// 更新包的落地目录：`cacheDir/updates`。
    ///
    /// 放在 cache 而不是 files 有两个理由：系统在空间紧张时会自己回收，
    /// 不会把旧安装包永久堆在用户机器上；同时它正好落在 [file_paths.xml]
    /// 声明的 `<cache-path path=".">` 里，FileProvider 不必额外开目录。
    private fun updatesDir(): java.io.File =
        java.io.File(cacheDir, "updates").apply { mkdirs() }

    /// 当前是否允许本应用拉起安装器。Android 8.0 以下没有这道开关。
    private fun canInstallPackages(): Boolean = try {
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()
    } catch (e: Exception) {
        // 极少数 ROM 不实现这个 API：按「可以装」处理，交给安装器自己判断。
        true
    }

    /// 打开「安装未知应用」的系统授权页，并直接定位到本应用。
    private fun openInstallPermissionSettings(): Boolean = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
                    .setData(AndroidUri.parse("package:$packageName"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            true
        } else {
            // 老系统没有这条设置页，等于已经授权。
            true
        }
    } catch (e: Exception) {
        // 个别 ROM 砍掉了这个入口：退回本应用的系统详情页，用户还能自己找。
        try {
            startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                    .setData(AndroidUri.parse("package:$packageName"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            true
        } catch (e2: Exception) {
            false
        }
    }

    /// 拉起系统安装器。返回 `"ok"` / `"need_permission"`，其余是给用户看的失败说明。
    ///
    /// 为什么必须先查 [canInstallPackages]：Android 8.0 起直接 startActivity 会
    /// 抛 ActivityNotFoundException（部分 ROM 报 SecurityException），用户只看到
    /// 「安装失败」却不知道要去开一开关。提前返回 need_permission，Dart 侧就能
    /// 弹一句「去授权」并一键跳到系统设置。
    private fun installApk(path: String): String {
        if (path.isEmpty()) return "安装包路径为空"
        val file = java.io.File(path)
        if (!file.exists() || !file.isFile) return "安装包不存在，请重新下载"
        if (!canInstallPackages()) return "need_permission"
        return try {
            // authority 必须与 AndroidManifest 里的 ${applicationId}.fileprovider 一致。
            val uri = androidx.core.content.FileProvider.getUriForFile(
                this, "$packageName.fileprovider", file
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_ACTIVITY_NEW_TASK
                )
            }
            startActivity(intent)
            "ok"
        } catch (e: Exception) {
            "打开安装器失败：${e.message ?: e.javaClass.simpleName}"
        }
    }

    /// 用系统浏览器打开链接（更新日志 / 浏览器下载兜底）。返回是否真的拉起。
    private fun openUrl(url: String): Boolean = try {
        if (url.isEmpty()) {
            false
        } else {
            startActivity(
                Intent(Intent.ACTION_VIEW, AndroidUri.parse(url))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            true
        }
    } catch (e: Exception) {
        false
    }

    /// 读取当前系统 HTTP/HTTPS 代理，格式 "host:port"；无代理返回空串。
    /// 优先用 ConnectivityManager 的 LinkProperties.httpProxy（Android M+），
    /// 取不到再回退 JVM 系统属性。整段吞异常，探测失败绝不让 App 崩掉。
    private fun readSystemHttpProxy(): String {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                val proxy = cm?.defaultProxy
                    ?: cm?.activeNetwork?.let { cm.getLinkProperties(it) }?.httpProxy
                val host = proxy?.host
                val port = proxy?.port
                if (!host.isNullOrBlank() && port != null && port in 1..65535) {
                    return if (host.contains(':')) "[$host]:$port" else "$host:$port"
                }
            }
        } catch (e: Exception) {
            // 系统服务不可用 / ROM 不实现：继续走系统属性兜底。
        }
        try {
            for (scheme in arrayOf("https", "http")) {
                val host = System.getProperty("$scheme.proxyHost")
                val port = System.getProperty("$scheme.proxyPort")?.toIntOrNull()
                if (!host.isNullOrBlank() && port != null && port in 1..65535) {
                    return if (host.contains(':')) "[$host]:$port" else "$host:$port"
                }
            }
        } catch (e: Exception) {
            // 属性读取失败：按无代理处理。
        }
        return ""
    }

    /// 把 PNG 字节写进 MediaStore.Pictures/GTListen（Q+）或 cacheDir +
    /// FileProvider（<Q），返回可供 ACTION_SEND 的 content:// Uri；任何一步失败
    /// 都返回 null。纯磁盘/MediaStore 操作，运行在 backgroundExecutor 上。
    private fun writePngToMediaStore(bytes: ByteArray): AndroidUri? = try {
        if (bytes.isEmpty()) return null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = android.content.ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, "GTListen_${System.currentTimeMillis()}.png")
                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/GTListen")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val inserted = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: return null
            try {
                resolver.openOutputStream(inserted)?.use { it.write(bytes) } ?: return null
                values.clear()
                values.put(MediaStore.Images.Media.IS_PENDING, 0)
                resolver.update(inserted, values, null, null)
            } catch (e: Exception) {
                resolver.delete(inserted, null, null)
                return null
            }
            inserted
        } else {
            // 老设备：回落到应用私有缓存目录 + FileProvider（这里简单写 filesDir，
            // 若未配置 FileProvider 则分享会失败并返回 null，Dart 侧照常回落）。
            val file = java.io.File(cacheDir, "GTListen_${System.currentTimeMillis()}.png")
            file.writeBytes(bytes)
            androidx.core.content.FileProvider.getUriForFile(
                this, "$packageName.fileprovider", file
            )
        }
    } catch (e: Exception) {
        null
    }

    /// 切换 audio session：session id 变了就释放旧效果器，避免旧 session 上的
    /// Equalizer 抢着处理新曲目。
    private fun ensureFxSession(sessionId: Int): Boolean {
        if (sessionId <= 0) return false
        try {
            if (audioFxSessionId != sessionId) {
                releaseAudioFx()
                audioFxSessionId = sessionId
            }
            return true
        } catch (t: Throwable) {
            return false
        }
    }

    /// 应用 5 段 EQ。Dart 侧已夹到 ±12 dB，这里再按设备 bandLevelRange 夹一次，
    /// 并把 dB × 100 转成 millibels。设备频段数可能多于 5，多出来的补 0。
    ///
    /// [preset] == "off"（或显式 [enabled] == false）时只把已有实例禁用，
    /// **不**新建 Equalizer、也**不**置 enabled = true —— 「关闭」必须真的是关闭。
    private fun applyEq(
        sessionId: Int,
        bands: List<Number>,
        preset: String,
        enabled: Boolean? = null,
    ): Boolean = try {
        if (!ensureFxSession(sessionId)) false else {
            val off = preset == "off" || enabled == false
            val existing = equalizer
            if (off) {
                // 还没建过效果器：本来就没开，直接成功返回，别为「关闭」创建它。
                existing?.enabled = false
                true
            } else {
                val eq = existing ?: Equalizer(0, sessionId).also { equalizer = it }
                val range = eq.bandLevelRange
                val min = range?.get(0)?.toInt() ?: -1200
                val max = range?.get(1)?.toInt() ?: 1200
                val count = eq.numberOfBands.toInt().coerceAtLeast(1)
                for (band in 0 until count) {
                    val db = bands.getOrNull(band)?.toDouble() ?: 0.0
                    val milli = (db * 100).toInt().coerceIn(min, max).toShort()
                    eq.setBandLevel(band.toShort(), milli)
                }
                eq.enabled = true
                true
            }
        }
    } catch (t: Throwable) {
        false
    }

    /// Sound Check：LoudnessEnhancer 只做温和补偿（默认 0 / 负值轻压），
    /// 具体响度归一化在 Dart 侧乘到播放器音量上。
    private fun applySoundCheck(sessionId: Int, enabled: Boolean): Boolean = try {
        if (!ensureFxSession(sessionId)) false else {
            if (!enabled) {
                // 跟 applyEq 的 off 分支一致：只禁用已有实例，绝不为「关闭」
                // 新建一个 LoudnessEnhancer 挂在音频 session 上空转。
                loudnessEnhancer?.enabled = false
                true
            } else {
                val le = loudnessEnhancer
                    ?: LoudnessEnhancer(sessionId).also { loudnessEnhancer = it }
                // 0 = 不做额外放大；Dart 侧已按响度乘好音量。
                le.setTargetGain(0)
                le.enabled = true
                true
            }
        }
    } catch (t: Throwable) {
        false
    }

    private fun releaseAudioFx() {
        try { equalizer?.release() } catch (t: Throwable) {}
        try { loudnessEnhancer?.release() } catch (t: Throwable) {}
        equalizer = null
        loudnessEnhancer = null
        audioFxSessionId = 0
    }

    /// 当前媒体音量，归一化到 0.0..1.0。
    ///
    /// 取不到最大档（max <= 0，个别 ROM 在音频服务还没起来时会这样）时返回
    /// 1.0：宁可让 UI 显示满格，也不要除零或画成 0（那会让用户以为静音了）。
    private fun currentMediaVolume(): Double {
        val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return 1.0
        val current = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
        return (current.toDouble() / max.toDouble()).coerceIn(0.0, 1.0)
    }

    /// 按 0.0..1.0 写媒体音量，返回是否成功。
    ///
    /// `flags = 0`：拖动时**不要**弹系统音量 OSD —— 播放页自己的音量条就是
    /// 反馈，系统那条浮层正好盖在被拖的轨道上。
    private fun applyMediaVolume(volume: Double): Boolean {
        val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return false
        val index = Math.round(volume * max).toInt().coerceIn(0, max)
        return try {
            audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, index, 0)
            true
        } catch (e: Exception) {
            // 勿扰模式 / 部分 ROM 会拒绝改音量：返回 false，Dart 侧静默降级
            // 到 player.setVolume，页面不崩。
            false
        }
    }

    private fun pushMediaVolume() {
        volumeSink?.success(currentMediaVolume())
    }

    private fun registerVolumeReceiver() {
        if (volumeReceiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(VOLUME_CHANGED_ACTION)
            addAction(STREAM_VOLUME_CHANGED_ACTION)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                // Android 13+ 注册广播必须显式声明导出性。音量广播由 system_server
                // 发出，NOT_EXPORTED 照样收得到，也不把这条通道暴露给别的应用。
                registerReceiver(volumeReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(volumeReceiver, filter)
            }
            volumeReceiverRegistered = true
        } catch (e: Exception) {
            // 极少数 ROM 限制注册：不该让播放页挂掉，音量条退回本地值。
            volumeReceiverRegistered = false
        }
    }

    private fun unregisterVolumeReceiver() {
        if (!volumeReceiverRegistered) return
        volumeReceiverRegistered = false
        try {
            unregisterReceiver(volumeReceiver)
        } catch (e: IllegalArgumentException) {
            // 已经注销过（Activity 重建 / onCancel 与 onDestroy 先后到）：忽略。
        }
    }

    // ── 音频输出设备（Android 版 AirPlay） ──────────────────────────────────

    /// 把 AudioDeviceInfo.TYPE_* 归到 Dart 侧认识的那一档。
    private fun classifyOutputType(type: Int): String = when (type) {
        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
        AudioDeviceInfo.TYPE_BLE_HEADSET,
        AudioDeviceInfo.TYPE_BLE_SPEAKER -> "bluetooth"
        AudioDeviceInfo.TYPE_WIRED_HEADSET,
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "wiredHeadset"
        AudioDeviceInfo.TYPE_USB_HEADSET,
        AudioDeviceInfo.TYPE_USB_DEVICE -> "usb"
        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "speaker"
        else -> "other"
    }

    /// 当前活跃输出类型：有外接设备（蓝牙 / 有线 / USB）时优先，否则内置扬声器。
    private fun activeOutputType(devices: List<AudioDeviceInfo>): String {
        // Android 13+ 直接查询媒体属性对应的真实路由设备，比枚举所有已连接设备更准。
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            try {
                val attrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
                val mediaDevices = audioManager.getAudioDevicesForAttributes(attrs)
                if (!mediaDevices.isNullOrEmpty()) {
                    val mediaTypes = mediaDevices
                        .map { classifyOutputType(it.type) }
                        .filter { it != "other" }
                    if (mediaTypes.isNotEmpty()) {
                        return when {
                            mediaTypes.contains("bluetooth") -> "bluetooth"
                            mediaTypes.contains("wiredHeadset") -> "wiredHeadset"
                            mediaTypes.contains("usb") -> "usb"
                            else -> "speaker"
                        }
                    }
                }
            } catch (e: Exception) {
                // ROM 不支持或拒绝查询：回退到传入的设备列表。
            }
        }
        val types = devices.map { classifyOutputType(it.type) }
        return when {
            types.contains("bluetooth") -> "bluetooth"
            types.contains("wiredHeadset") -> "wiredHeadset"
            types.contains("usb") -> "usb"
            else -> "speaker"
        }
    }

    /// 同一副蓝牙耳机会同时暴露多个 profile（A2DP 媒体 / BLE / SCO 通话）。
    /// 面板只该显示一条，取「音质最好、最像用户在听歌」的那个 profile 当代表：
    /// A2DP (0) > BLE (1) > SCO (2)。数字越小优先级越高。
    private fun bluetoothProfileRank(type: Int): Int = when (type) {
        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> 0
        AudioDeviceInfo.TYPE_BLE_HEADSET,
        AudioDeviceInfo.TYPE_BLE_SPEAKER -> 1
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> 2
        else -> 3
    }

    /// 蓝牙设备可用的物理地址（API 28+）；没有/是占位零地址时返回 null。
    ///
    /// 同一个逻辑设备的 A2DP 与 SCO 两条 AudioDeviceInfo 的 `id` 不同，但地址
    /// 相同 —— 这是最可靠的去重键。拿不到地址才退回按 productName 归一化去重。
    private fun bluetoothAddressOf(device: AudioDeviceInfo): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return null
        val address = try {
            device.address
        } catch (e: Exception) {
            null
        }
        val trimmed = address?.trim()?.lowercase() ?: return null
        if (trimmed.isEmpty() || trimmed == "00:00:00:00:00:00") return null
        return trimmed
    }

    private fun deviceLabel(type: String, device: AudioDeviceInfo): String = when (type) {
        "speaker" -> "手机扬声器"
        "bluetooth" -> device.productName?.toString()?.takeIf { it.isNotBlank() } ?: "蓝牙设备"
        "wiredHeadset" -> "有线耳机"
        "usb" -> "USB 音频设备"
        else -> "音频设备"
    }

    /// 去重键：扬声器只有一条；蓝牙优先按地址、否则按归一化名称；有线/USB 按名称。
    private fun logicalDeviceKey(type: String, device: AudioDeviceInfo, label: String): String {
        val normalized = label.trim().lowercase()
        return when (type) {
            "speaker" -> "speaker"
            "bluetooth" -> bluetoothAddressOf(device)?.let { "bluetooth:addr:$it" }
                ?: "bluetooth:name:$normalized"
            else -> "$type:$normalized"
        }
    }

    /// 列举已连接的输出设备，去重并标记活跃项。
    ///
    /// 两条硬约束：
    ///  1. 同一逻辑设备只留一条 —— 连接 Xiaomi Buds 4 Pro 时 Android 会同时报
    ///     A2DP / SCO / BLE 三条，以前按 `"$type:${device.id}"` 去重，于是面板里
    ///     出现两条同名条目；现在按地址（或名称）合并，并让高优先级 profile 胜出。
    ///  2. 最多一条 `active == true` —— 以前给所有 `type == activeOutputType` 的
    ///     条目都标了 true，两条蓝牙就都写着「当前输出」并打勾。
    private fun listAudioOutputDevices(): List<Map<String, Any>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return listOf(
                mapOf(
                    "id" to "speaker",
                    "name" to "手机扬声器",
                    "type" to "speaker",
                    "active" to true,
                ),
            )
        }
        return try {
            val all = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).toList()
            val active = activeOutputType(all)
            // key -> (profile 优先级, 条目)。LinkedHashMap 保持首次出现的顺序，
            // 「当前输出」的挑选因此稳定可预测。
            val chosen = LinkedHashMap<String, Pair<Int, MutableMap<String, Any>>>()
            for (device in all) {
                val type = classifyOutputType(device.type)
                // 只保留认识的类型；其它（如 HDMI / 电话听筒）先不摆进面板。
                if (type == "other") continue
                val label = deviceLabel(type, device)
                val key = logicalDeviceKey(type, device, label)
                val rank = if (type == "bluetooth") bluetoothProfileRank(device.type) else 0
                val existing = chosen[key]
                if (existing == null) {
                    val entry = mutableMapOf<String, Any>(
                        "id" to "$type:${device.id}",
                        "name" to label,
                        "type" to type,
                    )
                    chosen[key] = rank to entry
                } else if (rank < existing.first) {
                    // 同一副耳机又报了一个更合适的 profile（例如 A2DP 在 SCO 之后
                    // 才出现）：换掉旧条目，但沿用首次出现的顺序。
                    existing.second["id"] = "$type:${device.id}"
                    existing.second["name"] = label
                    chosen[key] = rank to existing.second
                }
            }
            // 只给第一条命中 activeOutputType 的条目打勾，绝不同时标多条。
            var activeAssigned = false
            val result = chosen.values.map { (_, entry) ->
                val isActive = !activeAssigned && entry["type"] == active
                if (isActive) activeAssigned = true
                entry + ("active" to isActive)
            }
            // 某些 ROM 连内置扬声器都不报：补一条，别让面板空着。
            if (result.none { it["active"] == true }) {
                result + mapOf(
                    "id" to "speaker",
                    "name" to "手机扬声器",
                    "type" to "speaker",
                    "active" to true,
                )
            } else {
                result
            }
        } catch (e: Exception) {
            listOf(
                mapOf(
                    "id" to "speaker",
                    "name" to "手机扬声器",
                    "type" to "speaker",
                    "active" to true,
                ),
            )
        }
    }

    /// 唤起系统媒体输出切换面板。Android 11+ 先发 SystemUI 的公开广播，
    /// 失败再回退到 Android 10+ 系统音量面板 / 蓝牙设置 / 声音设置。全部 try/catch，绝不崩。
    private fun openSystemOutputPicker(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val mediaOutput = Intent("com.android.systemui.action.LAUNCH_MEDIA_OUTPUT_DIALOG")
                    .setPackage("com.android.systemui")
                    .putExtra("package_name", packageName)
                val receivers = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    packageManager.queryBroadcastReceivers(
                        mediaOutput,
                        PackageManager.ResolveInfoFlags.of(0),
                    )
                } else {
                    @Suppress("DEPRECATION")
                    packageManager.queryBroadcastReceivers(mediaOutput, 0)
                }
                // sendBroadcast 对无接收者或权限不足不会抛异常，因此必须先确认
                // 存在对外暴露的接收者，否则直接回退到系统音量面板。
                if (receivers.any { it.activityInfo?.exported == true }) {
                    sendBroadcast(mediaOutput)
                    return true
                }
            } catch (e: Exception) {
                // 部分 ROM 不接受这条隐式广播，继续往下试。
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val volumePanel = Intent(Settings.Panel.ACTION_VOLUME)
            if (volumePanel.resolveActivity(packageManager) != null) {
                try {
                    startActivity(volumePanel)
                    return true
                } catch (e: Exception) {
                    // 没有 Activity 能处理：继续回退。
                }
            }
        }
        val fallbacks = listOf(Settings.ACTION_BLUETOOTH_SETTINGS, Settings.ACTION_SOUND_SETTINGS)
        for (action in fallbacks) {
            try {
                startActivity(Intent(action))
                return true
            } catch (e: Exception) {
                // 继续试下一档。
            }
        }
        Toast.makeText(this, "请在系统设置中选择音频输出设备", Toast.LENGTH_SHORT).show()
        return false
    }

    /// 切换设备。三方 App 无法直接强制切换 STREAM_MUSIC（setCommunicationDevice
    /// 只作用于通话流且会钉死通话路由），统一交给系统媒体输出面板处理。
    private fun selectAudioOutputDevice(deviceId: String): Boolean {
        return openSystemOutputPicker()
    }

    private fun pushAudioOutputDevices() {
        runOnUiThread { audioOutputSink?.success(listAudioOutputDevices()) }
    }

    private fun registerAudioDeviceCallback() {
        if (audioDeviceCallbackRegistered) return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            audioManager.registerAudioDeviceCallback(audioDeviceCallback, mainHandler)
            audioDeviceCallbackRegistered = true
        } catch (e: Exception) {
            audioDeviceCallbackRegistered = false
        }
    }

    private fun unregisterAudioDeviceCallback() {
        if (!audioDeviceCallbackRegistered) return
        audioDeviceCallbackRegistered = false
        try {
            audioManager.unregisterAudioDeviceCallback(audioDeviceCallback)
        } catch (e: Exception) {
            // 已经注销过：忽略。
        }
    }

    override fun onPause() {
        liquidSfx.stopAll()
        super.onPause()
    }

    override fun onDestroy() {
        mirror?.cancel()
        // 音量广播是注册在 Activity 上的：不在这里注销，Activity 销毁后
        // system_server 还拿着这个 receiver（以及它背后的 Dart 侧回调）。
        volumeSink = null
        audioOutputSink = null
        MusicAppWidgetProvider.actionListener = null
        unregisterVolumeReceiver()
        unregisterAudioDeviceCallback()
        backgroundExecutor.shutdown()
        liquidSfx.dispose()
        releaseAudioFx()
        releaseResolveLock()
        super.onDestroy()
    }

    private companion object {
        const val INCOMING_IMPORT_CHANNEL = "com.yg.gt_listen/incoming_import"
        const val MAX_INCOMING_IMPORT_BYTES = 8 * 1024 * 1024 + 1024
        const val IMPORT_CONSUMED_EXTRA = "gt_listen_import_consumed"
        const val NETWORK_CHANNEL = "com.yg.gt_listen/network"
        const val LOCAL_MUSIC_CHANNEL = "com.yg.gt_listen/local_music"
        const val HOME_WIDGET_CHANNEL = "com.yg.gt_listen/home_widget"
        const val ISLAND_CHANNEL = "com.yg.gt_listen/island"
        const val DOWNLOAD_CHANNEL = "com.yg.gt_listen/downloads"
        const val SECRET_CHANNEL = "com.yg.gt_listen/secretbox"
        const val LIQUID_SFX_CHANNEL = "com.yg.gt_listen/liquid_sfx"
        const val VOLUME_CHANNEL = "com.yg.gt_listen/volume"
        const val VOLUME_EVENTS_CHANNEL = "com.yg.gt_listen/volume_events"
        const val AUDIO_FX_CHANNEL = "com.yg.gt_listen/audio_fx"
        const val AUDIO_OUTPUT_CHANNEL = "com.yg.gt_listen/audio_output"
        const val AUDIO_OUTPUT_EVENTS_CHANNEL = "com.yg.gt_listen/audio_output_events"
        const val SHARE_CHANNEL = "com.yg.gt_listen/share"
        const val APP_UPDATE_CHANNEL = "com.yg.gt_listen/app_update"

        // AudioManager 里没有公开的常量可引用（VOLUME_CHANGED_ACTION 一直是
        // 平台内部字符串），所以照系统源码写死。
        const val VOLUME_CHANGED_ACTION = "android.media.VOLUME_CHANGED_ACTION"
        const val STREAM_VOLUME_CHANGED_ACTION =
            "android.media.STREAM_VOLUME_CHANGED_ACTION"
        const val EXTRA_VOLUME_STREAM_TYPE = "android.media.EXTRA_VOLUME_STREAM_TYPE"
    }
}
