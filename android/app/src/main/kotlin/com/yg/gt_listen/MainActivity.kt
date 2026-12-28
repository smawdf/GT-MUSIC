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
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import android.net.Uri as AndroidUri
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.lang.ref.WeakReference
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/// 一条待分享文件的原生快照（Dart 侧 name/bytes/mime 的强类型副本）。
private data class ShareItem(val name: String, val bytes: ByteArray, val mime: String?)

/// 进程级后台原生资源宿主。
///
/// 后台播放期间共享 FlutterEngine 归 AudioService 持有，MainActivity 随时可能因
/// 用户按返回键或内存回收而被销毁。此前线程池、AudioFx（Equalizer/LoudnessEnhancer）、
/// 解析保活锁及各 MethodChannel 回调都强绑在 MainActivity 上，Activity 一销毁就会
/// 误杀后台音效、释放解析锁、关掉线程池并泄漏 Activity。
/// 提升到进程级单例并只持有 applicationContext 与弱引用 Activity 后，Activity 销毁
/// 不再中断任何后台能力，也不再发生 Activity 泄漏。
private object NativeBackgroundHost {
    val backgroundExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    val mainHandler: Handler = Handler(Looper.getMainLooper())

    @Volatile
    private var activeActivityRef: WeakReference<MainActivity>? = null

    fun attach(activity: MainActivity) {
        activeActivityRef = WeakReference(activity)
    }

    fun detach(activity: MainActivity) {
        if (activeActivityRef?.get() === activity) {
            activeActivityRef = null
        }
    }

    fun activeActivity(): MainActivity? =
        activeActivityRef?.get()?.takeIf { !it.isFinishing && !it.isDestroyed }

    // ── 进程级原生音效（跨 Activity 销毁存活） ──────────────────────────────────
    private var audioFxSessionId = 0
    private var equalizer: Equalizer? = null
    private var loudnessEnhancer: LoudnessEnhancer? = null

    @Synchronized
    private fun ensureFxSession(sessionId: Int): Boolean {
        if (sessionId <= 0) return false
        return try {
            if (audioFxSessionId != sessionId) {
                releaseAudioFx()
                audioFxSessionId = sessionId
            }
            true
        } catch (t: Throwable) {
            false
        }
    }

    @Synchronized
    fun applyEq(
        sessionId: Int,
        bands: List<Number>,
        preset: String,
        enabled: Boolean? = null,
    ): Boolean = try {
        if (!ensureFxSession(sessionId)) false else {
            val off = preset == "off" || enabled == false
            val existing = equalizer
            if (off) {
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

    @Synchronized
    fun applySoundCheck(sessionId: Int, enabled: Boolean): Boolean = try {
        if (!ensureFxSession(sessionId)) false else {
            if (!enabled) {
                loudnessEnhancer?.enabled = false
                true
            } else {
                val le = loudnessEnhancer
                    ?: LoudnessEnhancer(sessionId).also { loudnessEnhancer = it }
                le.setTargetGain(0)
                le.enabled = true
                true
            }
        }
    } catch (t: Throwable) {
        false
    }

    @Synchronized
    fun releaseAudioFx() {
        try { equalizer?.release() } catch (t: Throwable) {}
        try { loudnessEnhancer?.release() } catch (t: Throwable) {}
        equalizer = null
        loudnessEnhancer = null
        audioFxSessionId = 0
    }

    // ── 后台解析保活锁（带硬超时，跨 Activity 销毁存活） ─────────────────────────
    private var resolveWakeLock: PowerManager.WakeLock? = null
    private var resolveWifiLock: WifiManager.WifiLock? = null
    private val wifiLockReleaseRunnable = Runnable { releaseResolveLock() }

    @Synchronized
    fun acquireResolveLock(appContext: Context, timeoutMs: Long = 90_000L) {
        val clamped = timeoutMs.coerceIn(5_000L, 120_000L)
        try {
            if (resolveWakeLock == null) {
                val pm = appContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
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
                val wifi = appContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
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

    @Synchronized
    fun releaseResolveLock() {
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

    // ── 纯 applicationContext 的网络/后台状态/媒体音量读写 ───────────────────────
    fun currentNetworkTransport(appContext: Context): String = try {
        val connectivity = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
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

    fun backgroundStatus(appContext: Context): Map<String, Any> {
        val connectivity = try {
            appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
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
            appContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
        } catch (e: Exception) {
            null
        }
        val ignored = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && pm != null) {
            try { pm.isIgnoringBatteryOptimizations(appContext.packageName) } catch (e: Exception) { false }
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
            "transport" to currentNetworkTransport(appContext),
            "hasInternet" to (caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true),
            "validated" to (caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true),
            "batteryOptimizationIgnored" to ignored,
            "powerSaveMode" to powerSave,
            "restrictBackgroundStatus" to restrictBackground,
        )
    }

    fun requestIgnoreBatteryOptimizations(appContext: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val launcher: Context = activeActivity() ?: appContext
        try {
            launcher.startActivity(
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    AndroidUri.parse("package:${appContext.packageName}"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            return true
        } catch (e: Exception) {
            try {
                launcher.startActivity(
                    Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                return true
            } catch (e2: Exception) {
                return false
            }
        }
    }

    fun currentMediaVolume(appContext: Context): Double {
        val am = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return 1.0
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return 1.0
        val current = am.getStreamVolume(AudioManager.STREAM_MUSIC)
        return (current.toDouble() / max.toDouble()).coerceIn(0.0, 1.0)
    }

    fun applyMediaVolume(appContext: Context, volume: Double): Boolean {
        val am = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return false
        val index = Math.round(volume * max).toInt().coerceIn(0, max)
        return try {
            am.setStreamVolume(AudioManager.STREAM_MUSIC, index, 0)
            true
        } catch (e: Exception) {
            false
        }
    }

    fun createVolumeStreamHandler(appContext: Context): EventChannel.StreamHandler =
        object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                activeActivity()?.attachVolumeSink(events)
                events?.success(currentMediaVolume(appContext))
            }

            override fun onCancel(arguments: Any?) {
                activeActivity()?.detachVolumeSink()
            }
        }

    fun createAudioOutputStreamHandler(): EventChannel.StreamHandler =
        object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                activeActivity()?.attachAudioOutputSink(events)
            }

            override fun onCancel(arguments: Any?) {
                activeActivity()?.detachAudioOutputSink()
            }
        }
}

// 媒体会话要求宿主 Activity 继承 AudioServiceActivity（而非 FlutterActivity）：
// 它把同一个 FlutterEngine 共享给 AudioService，通知点击、媒体键、耳机线控
// 才能回到正在跑的播放器，而不是另起一个空引擎。
class MainActivity : AudioServiceActivity() {
    private var mirror: LanzouDownload? = null
    private val liquidSfx = LiquidSoundEngine()

    // 120Hz 高刷屏：已选定的物理刷新率与 Flutter SurfaceView 回调注册状态。
    private var highRefreshRateHz: Float = 0f
    private var surfaceCallbackAttached: Boolean = false

    // 共享进程级单线程串行执行器与主线程 Handler（不随 Activity 销毁而关闭）。
    private val backgroundExecutor: ExecutorService
        get() = NativeBackgroundHost.backgroundExecutor
    private val mainHandler: Handler
        get() = NativeBackgroundHost.mainHandler

    // 外部“用 GT Music 打开 / 分享到 GT Music”的入站文件桥：Dart 侧
    // listen 之前先按 ACTION 读一次 pending，再注册 consumePending；引擎还没
    // 起来时收到的 intent 先攒在这里，不丢。
    private var incomingImportChannel: MethodChannel? = null
    private var incomingImportReady: Boolean = false
    private val pendingImportFiles = mutableListOf<Map<String, Any>>()

    // 系统媒体音量：播放页那条音量条读写 STREAM_MUSIC，实体音量键的变化再推回
    // Flutter，两边双向同步。
    private val audioManager: AudioManager by lazy {
        applicationContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager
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
        NativeBackgroundHost.attach(this)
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
        NativeBackgroundHost.attach(this)
        val appContext = applicationContext
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val bgExecutor = NativeBackgroundHost.backgroundExecutor
        val uiHandler = NativeBackgroundHost.mainHandler

        // 入站导入：经弱引用查当前 Activity，避免 MethodChannel 强持已销毁 Activity。
        incomingImportChannel = MethodChannel(
            messenger,
            INCOMING_IMPORT_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumePending" -> {
                        val act = NativeBackgroundHost.activeActivity()
                        if (act == null) {
                            result.success(emptyList<Map<String, Any>>())
                        } else {
                            act.incomingImportReady = true
                            val copy = act.pendingImportFiles.toList()
                            act.pendingImportFiles.clear()
                            result.success(copy)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
        val widgetChannel = MethodChannel(messenger, HOME_WIDGET_CHANNEL)
        widgetChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val title = call.argument<String>("title") ?: ""
                    val artist = call.argument<String>("artist") ?: ""
                    val playing = call.argument<Boolean>("playing") ?: false
                    val accentColor = (call.argument<Number>("accentColor") ?: 0).toInt()
                    val coverPath = call.argument<String>("coverPath") ?: ""
                    val hasTrack = call.argument<Boolean>("hasTrack") ?: false
                    try {
                        MusicAppWidgetProvider.enqueueUpdate(
                            appContext,
                            title,
                            artist,
                            playing,
                            accentColor,
                            coverPath,
                            hasTrack,
                            onSuccess = { uiHandler.post { result.success(true) } },
                            onError = { e ->
                                uiHandler.post {
                                    result.error("widget_update_failed", e.message, null)
                                }
                            },
                        )
                    } catch (e: Exception) {
                        result.error("widget_update_failed", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        // 不随 Activity 销毁清空：共享 FlutterEngine 在后台存活期间桌面小组件直连继续有效。
        MusicAppWidgetProvider.actionListener = { action ->
            try {
                widgetChannel.invokeMethod("action", action)
            } catch (e: Exception) {
                // 引擎已经不在了：小组件那边会自动回落媒体键。
            }
        }
        // 网络类型探测 / 后台诊断 / 后台解析保活锁：全走 appContext + 进程级宿主持久有效。
        MethodChannel(messenger, NETWORK_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "transport" -> result.success(NativeBackgroundHost.currentNetworkTransport(appContext))
                    "backgroundStatus" -> result.success(NativeBackgroundHost.backgroundStatus(appContext))
                    "requestIgnoreBatteryOptimizations" ->
                        result.success(NativeBackgroundHost.requestIgnoreBatteryOptimizations(appContext))
                    "acquireResolveLock" -> {
                        val timeoutMs = (call.argument<Number>("timeoutMs") ?: 90_000L).toLong()
                        NativeBackgroundHost.acquireResolveLock(appContext, timeoutMs)
                        result.success(true)
                    }
                    "releaseResolveLock" -> {
                        NativeBackgroundHost.releaseResolveLock()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(messenger, LOCAL_MUSIC_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scan" -> {
                        val act = NativeBackgroundHost.activeActivity()
                        if (act == null) {
                            result.success(
                                mapOf(
                                    "permissionDenied" to false,
                                    "tracks" to emptyList<Map<String, Any>>(),
                                )
                            )
                        } else if (!act.hasAudioReadPermission()) {
                            act.requestAudioReadPermissionIfNeeded()
                            result.success(
                                mapOf(
                                    "permissionDenied" to true,
                                    "tracks" to emptyList<Map<String, Any>>(),
                                )
                            )
                        } else {
                            try {
                                bgExecutor.execute {
                                    val payload = try {
                                        mapOf(
                                            "permissionDenied" to false,
                                            "tracks" to (NativeBackgroundHost.activeActivity()?.queryMediaStore()
                                                ?: emptyList()),
                                        )
                                    } catch (e: Exception) {
                                        mapOf(
                                            "permissionDenied" to false,
                                            "tracks" to emptyList<Map<String, Any>>(),
                                            "error" to (e.message ?: "扫描失败"),
                                        )
                                    }
                                    uiHandler.post { result.success(payload) }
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
        MethodChannel(messenger, ISLAND_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "diagnose" -> {
                        val playing = call.argument<Boolean>("playing") ?: false
                        try {
                            bgExecutor.execute {
                                try {
                                    val diagnosis = MiuiIsland.diagnose(appContext, playing)
                                    uiHandler.post { result.success(diagnosis) }
                                } catch (e: Throwable) {
                                    uiHandler.post {
                                        result.error("DIAGNOSE_FAILED", e.message, null)
                                    }
                                }
                            }
                        } catch (e: Exception) {
                            result.error("DIAGNOSE_FAILED", e.message, null)
                        }
                    }
                    "openNotificationSettings" -> {
                        MiuiIsland.openNotificationSettings(appContext)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        // 下载进度通知：纯 appContext，后台持久有效。
        MethodChannel(messenger, DOWNLOAD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "progress" -> {
                        val text = call.argument<String>("text") ?: ""
                        val percent = (call.argument<Number>("percent") ?: 0).toInt()
                        val indeterminate = call.argument<Boolean>("indeterminate") ?: false
                        try {
                            val intent = DownloadForegroundService.progressIntent(
                                appContext, text, percent, indeterminate,
                            )
                            ContextCompat.startForegroundService(appContext, intent)
                        } catch (_: IllegalStateException) {
                            // 含 Android 12+ 的 ForegroundServiceStartNotAllowedException（其子类）；
                            // 后台启动被系统拒绝时降级普通通知，绝不崩溃，也避免 API < 31 类校验风险。
                            MiuiIsland.showDownload(appContext, text, percent, indeterminate)
                        } catch (_: Exception) {
                            MiuiIsland.showDownload(appContext, text, percent, indeterminate)
                        }
                        result.success(true)
                    }
                    "done" -> {
                        val text = call.argument<String>("text") ?: ""
                        var dispatched = false
                        if (DownloadForegroundService.isForegroundRunning) {
                            try {
                                dispatched = appContext.startService(
                                    DownloadForegroundService.doneIntent(appContext, text),
                                ) != null
                            } catch (_: Exception) {
                                dispatched = false
                            }
                        }
                        if (!dispatched) {
                            MiuiIsland.showDownloadDone(appContext, text)
                        }
                        result.success(true)
                    }
                    "clear" -> {
                        var dispatched = false
                        if (DownloadForegroundService.isForegroundRunning) {
                            try {
                                dispatched = appContext.startService(
                                    DownloadForegroundService.clearIntent(appContext),
                                ) != null
                            } catch (_: Exception) {
                                dispatched = false
                            }
                        }
                        if (!dispatched) {
                            MiuiIsland.clearDownload(appContext)
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        // 登录态加密：不依赖 Activity，后台刷新登录态期间持续可用。
        MethodChannel(messenger, SECRET_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "encrypt" -> {
                        val plain = call.argument<String>("plain") ?: ""
                        try {
                            bgExecutor.execute {
                                try {
                                    val blob = SecretBox.encrypt(plain)
                                    uiHandler.post { result.success(blob) }
                                } catch (e: Exception) {
                                    uiHandler.post {
                                        result.error("encrypt_failed", e.message, null)
                                    }
                                }
                            }
                        } catch (e: Exception) {
                            result.error("encrypt_failed", e.message, null)
                        }
                    }
                    "decrypt" -> {
                        val blob = call.argument<String>("blob") ?: ""
                        try {
                            bgExecutor.execute {
                                try {
                                    val plain = SecretBox.decrypt(blob)
                                    uiHandler.post { result.success(plain) }
                                } catch (e: Exception) {
                                    uiHandler.post {
                                        result.error("decrypt_failed", e.message, null)
                                    }
                                }
                            }
                        } catch (e: Exception) {
                            result.error("decrypt_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // 液体主题切换同步提示音：纯前台 UI 音效，通过弱引用找当前 Activity。
        MethodChannel(messenger, LIQUID_SFX_CHANNEL)
            .setMethodCallHandler { call, result ->
                val sfx = NativeBackgroundHost.activeActivity()?.liquidSfx
                if (sfx == null) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "unlock" -> result.success(sfx.unlock())
                    "playOneShot" -> {
                        val pcm = call.argument<ByteArray>("pcm") ?: ByteArray(0)
                        val sr = (call.argument<Number>("sampleRate") ?: 22050).toInt()
                        val vol = (call.argument<Number>("volume") ?: 0.65).toFloat()
                        sfx.playOneShot(pcm, sr, vol)
                        result.success(true)
                    }
                    "startFlow" -> {
                        val pcm = call.argument<ByteArray>("pcm") ?: ByteArray(0)
                        val sr = (call.argument<Number>("sampleRate") ?: 22050).toInt()
                        val vol = (call.argument<Number>("volume") ?: 0.65).toFloat()
                        sfx.startFlow(pcm, sr, vol)
                        result.success(true)
                    }
                    "updateFlow" -> {
                        val vol = (call.argument<Number>("volume") ?: 0.65).toFloat()
                        sfx.updateFlow(vol)
                        result.success(true)
                    }
                    "stopFlow" -> {
                        val fadeOut = call.argument<Boolean>("fadeOut") ?: true
                        sfx.stopFlow(fadeOut)
                        result.success(true)
                    }
                    "stopAll" -> {
                        sfx.stopAll()
                        result.success(true)
                    }
                    "dispose" -> {
                        sfx.stopAll()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        // 系统媒体音量：纯 appContext，后台持久有效。
        MethodChannel(messenger, VOLUME_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getVolume" -> result.success(NativeBackgroundHost.currentMediaVolume(appContext))
                    "setVolume" -> {
                        val v = (call.argument<Number>("volume") ?: 1.0)
                            .toDouble()
                            .coerceIn(0.0, 1.0)
                        result.success(NativeBackgroundHost.applyMediaVolume(appContext, v))
                    }
                    else -> result.notImplemented()
                }
            }
        // 原生 EQ / Sound Check：归进程级 NativeBackgroundHost 持有，Activity 销毁不中断音效。
        MethodChannel(messenger, AUDIO_FX_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "applyEq" -> {
                        val sid = (call.argument<Number>("sessionId") ?: 0).toInt()
                        val bands = call.argument<List<Number>>("bands") ?: emptyList()
                        val preset = call.argument<String>("preset") ?: "off"
                        val enabled = call.argument<Boolean>("enabled")
                        result.success(NativeBackgroundHost.applyEq(sid, bands, preset, enabled))
                    }
                    "applySoundCheck" -> {
                        val sid = (call.argument<Number>("sessionId") ?: 0).toInt()
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        result.success(NativeBackgroundHost.applySoundCheck(sid, enabled))
                    }
                    else -> result.notImplemented()
                }
            }
        EventChannel(messenger, VOLUME_EVENTS_CHANNEL)
            .setStreamHandler(NativeBackgroundHost.createVolumeStreamHandler(appContext))
        MethodChannel(messenger, AUDIO_OUTPUT_CHANNEL)
            .setMethodCallHandler { call, result ->
                val act = NativeBackgroundHost.activeActivity()
                when (call.method) {
                    "listDevices" -> result.success(
                        act?.listAudioOutputDevices() ?: listOf(
                            mapOf(
                                "id" to "speaker",
                                "name" to "手机扬声器",
                                "type" to "speaker",
                                "active" to true,
                            ),
                        ),
                    )
                    "openSystemPicker" -> result.success(act?.openSystemOutputPicker() ?: false)
                    "selectDevice" -> {
                        val deviceId = call.argument<String>("deviceId") ?: ""
                        result.success(act?.selectAudioOutputDevice(deviceId) ?: false)
                    }
                    else -> result.notImplemented()
                }
            }
        EventChannel(messenger, AUDIO_OUTPUT_EVENTS_CHANNEL)
            .setStreamHandler(NativeBackgroundHost.createAudioOutputStreamHandler())
        MethodChannel(messenger, APP_UPDATE_CHANNEL)
            .setMethodCallHandler { call, result ->
                val act = NativeBackgroundHost.activeActivity()
                when (call.method) {
                    "cacheDir" -> result.success(File(appContext.cacheDir, "updates").apply { mkdirs() }.absolutePath)
                    "resolveLanzou" -> {
                        if (act == null) {
                            result.success(null)
                        } else {
                            act.mirror?.cancel()
                            val task = LanzouDownload(act, result)
                            act.mirror = task
                            task.start(
                                call.argument<String>("url").orEmpty(),
                                call.argument<String>("code").orEmpty(),
                            )
                        }
                    }
                    "cancelLanzou" -> {
                        act?.mirror?.cancel()
                        result.success(null)
                    }
                    "canInstallPackages" -> result.success(act?.canInstallPackages() ?: false)
                    "openInstallPermissionSettings" ->
                        result.success(act?.openInstallPermissionSettings() ?: false)
                    "installApk" ->
                        result.success(act?.installApk(call.argument<String>("path") ?: "") ?: "活动页面已关闭")
                    "openUrl" ->
                        result.success(act?.openUrl(call.argument<String>("url") ?: "") ?: false)
                    "systemProxy" -> result.success(act?.readSystemHttpProxy() ?: "")
                    else -> result.notImplemented()
                }
            }
        MethodChannel(messenger, SHARE_CHANNEL)
            .setMethodCallHandler { call, result ->
                val act = NativeBackgroundHost.activeActivity()
                if (act == null) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "shareImage" -> {
                        val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                        val title = call.argument<String>("title") ?: "gt_music"
                        val text = call.argument<String>("text") ?: ""
                        try {
                            bgExecutor.execute {
                                val current = NativeBackgroundHost.activeActivity()
                                val uri = current?.writePngToMediaStore(bytes)
                                uiHandler.post {
                                    val live = NativeBackgroundHost.activeActivity()
                                    if (uri == null || live == null) {
                                        result.success(false)
                                    } else {
                                        try {
                                            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                                                type = "image/png"
                                                putExtra(Intent.EXTRA_STREAM, uri)
                                                putExtra(Intent.EXTRA_TEXT, text)
                                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                            }
                                            live.startActivity(Intent.createChooser(sendIntent, title))
                                            result.success(true)
                                        } catch (e: Exception) {
                                            result.success(false)
                                        }
                                    }
                                }
                            }
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "saveImage" -> {
                        val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                        try {
                            bgExecutor.execute {
                                val uri = NativeBackgroundHost.activeActivity()?.writePngToMediaStore(bytes)
                                uiHandler.post {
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
                                act.startActivity(Intent.createChooser(sendIntent, title))
                                result.success(true)
                            } catch (e: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    "shareFiles" -> {
                        @Suppress("UNCHECKED_CAST")
                        val rawFiles = (call.arguments as? Map<*, *>)?.get("files") as? List<Map<*, *>>
                            ?: emptyList()
                        val title = call.argument<String>("title") ?: "gt_music"
                        val text = call.argument<String>("text") ?: ""
                        if (rawFiles.isEmpty()) {
                            result.success(false)
                        } else {
                            val files = rawFiles.mapNotNull { raw ->
                                val bytes = raw["bytes"] as? ByteArray ?: return@mapNotNull null
                                val name = (raw["name"] as? String)?.ifBlank { null } ?: return@mapNotNull null
                                ShareItem(name, bytes, raw["mime"] as? String)
                            }
                            try {
                                bgExecutor.execute {
                                    val uris = NativeBackgroundHost.activeActivity()?.writeShareFiles(files)
                                        ?: emptyList()
                                    uiHandler.post {
                                        val live = NativeBackgroundHost.activeActivity()
                                        if (uris.isEmpty() || live == null) {
                                            result.success(false)
                                            return@post
                                        }
                                        try {
                                            val sendIntent = if (uris.size == 1) {
                                                Intent(Intent.ACTION_SEND).apply {
                                                    type = files[0].mime?.takeIf { it.isNotBlank() } ?: "*/*"
                                                    putExtra(Intent.EXTRA_STREAM, uris[0])
                                                    clipData = ClipData.newUri(live.contentResolver, title, uris[0])
                                                }
                                            } else {
                                                Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                                                    type = "*/*"
                                                    putParcelableArrayListExtra(
                                                        Intent.EXTRA_STREAM,
                                                        ArrayList(uris),
                                                    )
                                                    val clip = ClipData.newUri(live.contentResolver, title, uris[0])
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
                                            live.startActivity(Intent.createChooser(sendIntent, title))
                                            result.success(true)
                                        } catch (e: Exception) {
                                            result.success(false)
                                        }
                                    }
                                }
                            } catch (e: Exception) {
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

    internal fun attachVolumeSink(events: EventChannel.EventSink?) {
        volumeSink = events
        registerVolumeReceiver()
    }

    internal fun detachVolumeSink() {
        volumeSink = null
        unregisterVolumeReceiver()
    }

    internal fun attachAudioOutputSink(events: EventChannel.EventSink?) {
        audioOutputSink = events
        registerAudioDeviceCallback()
        events?.success(listAudioOutputDevices())
    }

    internal fun detachAudioOutputSink() {
        audioOutputSink = null
        unregisterAudioDeviceCallback()
    }

    private fun pushMediaVolume() {
        volumeSink?.success(NativeBackgroundHost.currentMediaVolume(applicationContext))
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
        NativeBackgroundHost.detach(this)
        mirror?.cancel()
        // 音量广播 / 设备监听是挂在 Activity 实例上的，这里必须注销；
        // 但进程级的 AudioFx、解析保活锁、共享线程池与小组件直连不在此处破坏，
        // 保证 Activity 销毁后后台播放、均衡器、切歌解析和小组件控制继续正常工作。
        volumeSink = null
        audioOutputSink = null
        unregisterVolumeReceiver()
        unregisterAudioDeviceCallback()
        liquidSfx.dispose()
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
