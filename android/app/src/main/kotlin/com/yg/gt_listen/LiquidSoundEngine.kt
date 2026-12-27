package com.yg.gt_listen

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/**
 * 液体主题切换原生提示音引擎（基于 Android AudioTrack MODE_STATIC）。
 *
 * 刻意不走 MediaPlayer / ExoPlayer / AudioFocus：
 * - 使用 USAGE_ASSISTANCE_SONIFICATION + CONTENT_TYPE_SONIFICATION，与系统交互提示音同源；
 * - 绝不抢占 PlayerService 的媒体音频焦点，也不会改写通知栏 / 锁屏媒体会话；
 * - 所有操作在单线程串行执行且全量兜底捕获异常，音频硬件不可用时静默降级，不阻塞主题切换。
 */
internal class LiquidSoundEngine {
    private val executor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "gt-liquid-sfx").apply { isDaemon = true }
    }
    private val mainHandler = Handler(Looper.getMainLooper())
    private val lock = Any()

    private val activeOneShots = mutableListOf<AudioTrack>()
    private val fadingTracks = mutableSetOf<AudioTrack>()
    private var flowTrack: AudioTrack? = null
    private var flowVolume: Float = 0f
    private var flowGeneration: Int = 0
    private var disposed: Boolean = false

    private fun postToExecutor(block: () -> Unit) {
        synchronized(lock) {
            if (disposed) return
        }
        try {
            executor.execute(block)
        } catch (_: RejectedExecutionException) {
        }
    }

    fun unlock(): Boolean {
        synchronized(lock) {
            if (disposed) return false
        }
        return true
    }

    fun playOneShot(pcm: ByteArray, sampleRate: Int, volume: Float) {
        if (pcm.isEmpty() || sampleRate <= 0) return
        val gain = volume.coerceIn(0f, 1f)
        if (gain <= 0.001f) return
        val copy = pcm.copyOf()
        postToExecutor {
            synchronized(lock) {
                if (disposed) return@postToExecutor
                cleanupFinishedOneShotsLocked()
                // 限制并发短音轨上限，避免极端连点造成音轨句柄堆积。
                while (activeOneShots.size >= 3) {
                    releaseQuietly(activeOneShots.removeAt(0))
                }
                val track = createStaticTrack(copy, sampleRate, loop = false, gain = gain)
                    ?: return@postToExecutor
                try {
                    track.play()
                    activeOneShots.add(track)
                    val durationMs = ((copy.size / 2L) * 1000L / sampleRate).coerceAtLeast(60L) + 120L
                    mainHandler.postDelayed({
                        postToExecutor {
                            synchronized(lock) {
                                if (activeOneShots.remove(track)) {
                                    releaseQuietly(track)
                                }
                            }
                        }
                    }, durationMs)
                } catch (_: Throwable) {
                    releaseQuietly(track)
                }
            }
        }
    }

    fun startFlow(pcm: ByteArray, sampleRate: Int, volume: Float) {
        if (pcm.isEmpty() || sampleRate <= 0) return
        val gain = volume.coerceIn(0f, 1f)
        if (gain <= 0.001f) return
        val copy = pcm.copyOf()
        postToExecutor {
            synchronized(lock) {
                if (disposed) return@postToExecutor
                flowGeneration++
                stopFlowImmediateLocked()
                val track = createStaticTrack(copy, sampleRate, loop = true, gain = gain)
                    ?: return@postToExecutor
                try {
                    track.play()
                    flowTrack = track
                    flowVolume = gain
                } catch (_: Throwable) {
                    releaseQuietly(track)
                }
            }
        }
    }

    fun updateFlow(volume: Float) {
        val gain = volume.coerceIn(0f, 1f)
        postToExecutor {
            synchronized(lock) {
                if (disposed) return@postToExecutor
                val track = flowTrack ?: return@postToExecutor
                flowVolume = gain
                try {
                    track.setVolume(gain)
                } catch (_: Throwable) {
                }
            }
        }
    }

    fun stopFlow(fadeOut: Boolean) {
        postToExecutor {
            synchronized(lock) {
                val track = flowTrack ?: return@postToExecutor
                val gen = ++flowGeneration
                if (!fadeOut || flowVolume <= 0.02f || disposed) {
                    stopFlowImmediateLocked()
                    return@postToExecutor
                }
                val startVol = flowVolume
                flowTrack = null
                flowVolume = 0f
                fadingTracks.add(track)
                // 极短 40ms 阶梯淡出，消除骤停咔哒声；若新会话抢占则立即停止释放。
                val steps = 4
                for (step in 1..steps) {
                    val delayMs = step * 10L
                    mainHandler.postDelayed({
                        postToExecutor {
                            synchronized(lock) {
                                // 若已被 stopAll / dispose / 前一步异常处理释放，直接跳过避免重复释放。
                                if (!fadingTracks.contains(track)) return@postToExecutor
                                val nextVol = startVol * (1f - step.toFloat() / steps)
                                if (disposed || gen != flowGeneration || step == steps) {
                                    fadingTracks.remove(track)
                                    releaseQuietly(track)
                                } else {
                                    try {
                                        track.setVolume(nextVol.coerceAtLeast(0f))
                                    } catch (_: Throwable) {
                                        fadingTracks.remove(track)
                                        releaseQuietly(track)
                                    }
                                }
                            }
                        }
                    }, delayMs)
                }
            }
        }
    }

    fun stopAll() {
        postToExecutor {
            synchronized(lock) {
                flowGeneration++
                stopFlowImmediateLocked()
                releaseFadingTracksLocked()
                for (track in activeOneShots) {
                    releaseQuietly(track)
                }
                activeOneShots.clear()
            }
        }
    }

    fun dispose() {
        synchronized(lock) {
            if (disposed) return
            disposed = true
            flowGeneration++
            mainHandler.removeCallbacksAndMessages(null)
            stopFlowImmediateLocked()
            releaseFadingTracksLocked()
            for (track in activeOneShots) {
                releaseQuietly(track)
            }
            activeOneShots.clear()
        }
        executor.shutdownNow()
    }

    private fun releaseFadingTracksLocked() {
        val iterator = fadingTracks.iterator()
        while (iterator.hasNext()) {
            val track = iterator.next()
            iterator.remove()
            releaseQuietly(track)
        }
    }

    private fun stopFlowImmediateLocked() {
        val track = flowTrack
        flowTrack = null
        flowVolume = 0f
        if (track != null) {
            releaseQuietly(track)
        }
    }

    private fun cleanupFinishedOneShotsLocked() {
        val it = activeOneShots.iterator()
        while (it.hasNext()) {
            val t = it.next()
            val finished = try {
                t.playState != AudioTrack.PLAYSTATE_PLAYING
            } catch (_: Throwable) {
                true
            }
            if (finished) {
                releaseQuietly(t)
                it.remove()
            }
        }
    }

    private fun createStaticTrack(
        pcm: ByteArray,
        sampleRate: Int,
        loop: Boolean,
        gain: Float,
    ): AudioTrack? {
        val frameCount = pcm.size / 2
        if (frameCount <= 0) return null
        return try {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            val format = AudioFormat.Builder()
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                .setSampleRate(sampleRate)
                .build()
            val track = AudioTrack(
                attrs,
                format,
                pcm.size,
                AudioTrack.MODE_STATIC,
                AudioManager.AUDIO_SESSION_ID_GENERATE,
            )
            if (track.state != AudioTrack.STATE_INITIALIZED) {
                releaseQuietly(track)
                return null
            }
            val written = track.write(pcm, 0, pcm.size)
            if (written <= 0) {
                releaseQuietly(track)
                return null
            }
            if (loop) {
                track.setLoopPoints(0, frameCount, -1)
            }
            track.setVolume(gain)
            track
        } catch (_: Throwable) {
            null
        }
    }

    private fun releaseQuietly(track: AudioTrack) {
        try {
            if (track.playState == AudioTrack.PLAYSTATE_PLAYING) {
                track.pause()
                track.flush()
                track.stop()
            }
        } catch (_: Throwable) {
        }
        try {
            track.release()
        } catch (_: Throwable) {
        }
    }
}
