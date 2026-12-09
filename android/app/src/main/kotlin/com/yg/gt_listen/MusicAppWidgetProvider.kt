package com.yg.gt_listen

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.media.AudioManager
import android.view.KeyEvent
import android.widget.RemoteViews
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MusicAppWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        super.onUpdate(context, appWidgetManager, appWidgetIds)
        val pendingResult = goAsync()
        val appContext = context.applicationContext
        updateExecutor.execute {
            try {
                val saved = prefs(appContext)
                updateAll(
                    appContext,
                    saved.getString(KEY_TITLE, "") ?: "",
                    saved.getString(KEY_ARTIST, "") ?: "",
                    saved.getBoolean(KEY_PLAYING, false),
                    saved.getInt(KEY_ACCENT, DEFAULT_ACCENT),
                    saved.getString(KEY_COVER, "") ?: "",
                    saved.getBoolean(KEY_HAS_TRACK, false),
                )
            } catch (t: Throwable) {
                // 刷新失败只是桌面还停在上一帧，不影响播放器。
            } finally {
                pendingResult.finish()
            }
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_PREV -> dispatch(context, "prev", KeyEvent.KEYCODE_MEDIA_PREVIOUS)
            ACTION_TOGGLE -> dispatch(context, "toggle", KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE)
            ACTION_NEXT -> dispatch(context, "next", KeyEvent.KEYCODE_MEDIA_NEXT)
        }
    }

    private fun dispatch(context: Context, action: String, keyCode: Int) {
        val listener = actionListener
        if (listener != null) {
            listener(action)
            return
        }
        try {
            val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            audio.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
            audio.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, keyCode))
        } catch (e: Exception) {
            // 没有活着的媒体会话时按键会被忽略，这是系统行为，不该让桌面组件崩。
        }
    }

    companion object {
        const val ACTION_PREV = "com.yg.gt_listen.widget.PREV"
        const val ACTION_TOGGLE = "com.yg.gt_listen.widget.TOGGLE"
        const val ACTION_NEXT = "com.yg.gt_listen.widget.NEXT"
        private const val PREFS = "gt_home_widget"
        private const val KEY_TITLE = "title"
        private const val KEY_ARTIST = "artist"
        private const val KEY_PLAYING = "playing"
        private const val KEY_ACCENT = "accentColor"
        private const val KEY_COVER = "coverPath"
        private const val KEY_HAS_TRACK = "hasTrack"
        private const val DEFAULT_ACCENT = 0xFFFA243C.toInt()

        /// Flutter 侧还活着时由 MainActivity 注入；界面销毁后清空。
        @Volatile
        var actionListener: ((String) -> Unit)? = null

        // 封面解码 + AppWidgetManager IPC 全部走单条 daemon 线程，桌面刷新
        // 再重也不占主线程；onUpdate 用 goAsync 把 PendingIntent 的生命周期
        // 交给这条线程，结束（无论成败）必须 finish。
        private val updateExecutor: ExecutorService = Executors.newSingleThreadExecutor { r ->
            Thread(r, "gt-widget-update").apply { isDaemon = true }
        }

        private fun prefs(context: Context) =
            context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        fun updateAll(
            context: Context,
            title: String,
            artist: String,
            playing: Boolean,
            accentColor: Int,
            coverPath: String,
            hasTrack: Boolean,
        ) {
            try {
                prefs(context).edit()
                    .putString(KEY_TITLE, title)
                    .putString(KEY_ARTIST, artist)
                    .putBoolean(KEY_PLAYING, playing)
                    .putInt(KEY_ACCENT, accentColor)
                    .putString(KEY_COVER, coverPath)
                    .putBoolean(KEY_HAS_TRACK, hasTrack)
                    .apply()
                val appContext = context.applicationContext
                val manager = AppWidgetManager.getInstance(appContext)
                val ids = manager.getAppWidgetIds(
                    ComponentName(appContext, MusicAppWidgetProvider::class.java)
                )
                for (id in ids) {
                    val views = buildViews(appContext, title, artist, playing, accentColor, coverPath, hasTrack)
                    manager.updateAppWidget(id, views)
                }
            } catch (e: Exception) {
                // 刷新失败只是桌面还停在上一帧，不影响播放器。
            }
        }

        private fun pending(context: Context, action: String): PendingIntent {
            val intent = Intent(context, MusicAppWidgetProvider::class.java).setAction(action)
            return PendingIntent.getBroadcast(
                context,
                action.hashCode(),
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        /// 纯辅助：把位图按给定像素半径裁成圆角，避免桌面组件封面出现 90° 硬直角。
        /// 用 Shader 一次绘制完成，不额外分配同尺寸的大位图。
        fun roundCorners(bitmap: Bitmap, radiusPx: Float): Bitmap {
            if (radiusPx <= 0f) return bitmap
            val out = Bitmap.createBitmap(bitmap.width, bitmap.height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(out)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                shader = BitmapShader(bitmap, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            }
            val rect = RectF(0f, 0f, bitmap.width.toFloat(), bitmap.height.toFloat())
            canvas.drawRoundRect(rect, radiusPx, radiusPx, paint)
            return out
        }

        private fun decodeCover(path: String): Bitmap? {
            if (path.isEmpty()) return null
            return try {
                val file = File(path)
                if (!file.canRead()) return null
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(path, bounds)
                if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
                var sample = 1
                val max = 256
                while (bounds.outWidth / sample > max || bounds.outHeight / sample > max) {
                    sample *= 2
                }
                val options = BitmapFactory.Options().apply { inSampleSize = sample }
                BitmapFactory.decodeFile(path, options)
            } catch (e: OutOfMemoryError) {
                null
            } catch (e: Exception) {
                null
            }
        }

        private fun buildViews(
            context: Context,
            title: String,
            artist: String,
            playing: Boolean,
            accent: Int,
            coverPath: String,
            hasTrack: Boolean,
        ): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.widget_music_player)
            views.setTextViewText(R.id.widget_title, if (hasTrack) title else "GT Music")
            views.setTextViewText(R.id.widget_artist, if (hasTrack) artist else "还没有正在播放的音频")
            views.setInt(R.id.widget_button_play, "setColorFilter", accent)
            views.setImageViewResource(
                R.id.widget_button_play,
                if (playing) R.drawable.ic_widget_pause else R.drawable.ic_widget_play,
            )
            val bitmap = decodeCover(coverPath)
            if (bitmap != null) {
                // 10dp → px：RoundCorners 让封面跟 Apple Music 一样是柔角。
                val radiusPx = 10f * context.resources.displayMetrics.density
                views.setImageViewBitmap(R.id.widget_cover, roundCorners(bitmap, radiusPx))
            } else {
                views.setImageViewResource(R.id.widget_cover, R.drawable.ic_widget_note)
            }
            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val openPending = PendingIntent.getActivity(
                context,
                0,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_root, openPending)
            views.setOnClickPendingIntent(R.id.widget_button_prev, pending(context, ACTION_PREV))
            views.setOnClickPendingIntent(R.id.widget_button_play, pending(context, ACTION_TOGGLE))
            views.setOnClickPendingIntent(R.id.widget_button_next, pending(context, ACTION_NEXT))
            return views
        }
    }
}
