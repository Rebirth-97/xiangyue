package com.xiangyue.daoyan.music

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.text.TextUtils
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * 《享乐》听歌识曲与悬浮识别本机音频前台服务（适配 Android 10 ~ Android 16 / HyperOS 3）：
 * - `internal`：AudioPlaybackCapture + MediaProjection 直接捕获系统音频；若目标应用设置禁止内录（持续全 0 静音）自动无缝热切至麦克风拾音
 * - `mic`：优先采用 CDD 平坦频响 `VOICE_RECOGNITION` 音源（回退 `MIC`），支持 16kHz 直采与 48kHz 3:1 抗混叠降采样双保险
 * - 悬浮窗未授权或 Android 14-16 单次 MediaProjection 令牌失效时，点击「开始识曲」自动拉起授权弹窗并接力开识
 */
class SongRecognitionService : Service() {

    companion object {
        private const val TAG = "XiangYueSongRec"
        private const val CHANNEL_ID = "xiangyue_song_recognition_v1"
        private const val NOTIFICATION_ID = 202618

        const val ACTION_INIT_PROJECTION = "com.xiangyue.daoyan.music.rec.INIT_PROJECTION"
        const val ACTION_START_RECOGNITION = "com.xiangyue.daoyan.music.rec.START"
        const val ACTION_STOP_RECOGNITION = "com.xiangyue.daoyan.music.rec.STOP"
        const val ACTION_SHOW_FLOATING = "com.xiangyue.daoyan.music.rec.SHOW_FLOATING"
        const val ACTION_HIDE_FLOATING = "com.xiangyue.daoyan.music.rec.HIDE_FLOATING"
        const val ACTION_REQUEST_PROJECTION_FROM_OVERLAY =
            "com.xiangyue.daoyan.music.rec.REQUEST_PROJECTION_FROM_OVERLAY"

        const val EXTRA_MODE = "mode"
        const val EXTRA_RESULT_CODE = "resultCode"
        const val EXTRA_RESULT_DATA = "resultData"
        const val EXTRA_AUTO_START = "autoStart"
        const val EXTRA_SHOW_FLOATING = "showFloating"

        @Volatile
        var onEvent: ((Map<String, Any>) -> Unit)? = null

        @Volatile
        var onPlayRecognizedSong: ((Map<String, Any>) -> Unit)? = null

        @Volatile
        var hasActiveProjection: Boolean = false
            private set

        @Volatile
        var isFloatingVisible: Boolean = false
            private set

        @Volatile
        var isRecognizingNow: Boolean = false
            private set

        @Volatile
        var currentMode: String = "internal"
            private set
    }

    private data class OpenedRecorder(
        val record: AudioRecord,
        val captureRateHz: Int,
        val actualMode: String
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val captureExecutor = Executors.newSingleThreadExecutor()
    private val netExecutor = Executors.newCachedThreadPool()
    private val stopFlag = AtomicBoolean(false)
    private val sessionEpoch = AtomicInteger(0)

    private var mediaProjection: MediaProjection? = null
    private var windowManager: WindowManager? = null
    private var overlayRoot: LinearLayout? = null
    private var overlayParams: WindowManager.LayoutParams? = null
    private var statusBadgeTv: TextView? = null
    private var titleTv: TextView? = null
    private var subtitleTv: TextView? = null
    private var levelBarFill: View? = null
    private var actionBtn: TextView? = null
    private var modeBtn: TextView? = null
    private var playSyncBtn: TextView? = null
    private var playResultBtn: TextView? = null

    private var lastMatchedResult: Map<String, Any>? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action ?: return START_NOT_STICKY
        when (action) {
            ACTION_INIT_PROJECTION -> {
                val resultCode = intent.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED)
                val resultData = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(EXTRA_RESULT_DATA)
                }
                val mode = intent.getStringExtra(EXTRA_MODE) ?: "internal"
                val showFloating = intent.getBooleanExtra(EXTRA_SHOW_FLOATING, false)
                val autoStart = intent.getBooleanExtra(EXTRA_AUTO_START, false)
                currentMode = mode

                startForegroundWithType(wantProjection = true)
                initMediaProjection(resultCode, resultData)
                if (showFloating) {
                    showFloatingOverlay()
                }
                if (autoStart && hasActiveProjection) {
                    startRecognitionInternal("internal")
                }
            }
            ACTION_START_RECOGNITION -> {
                val mode = intent.getStringExtra(EXTRA_MODE) ?: currentMode
                currentMode = mode
                startForegroundWithType(wantProjection = (mode == "internal" || mediaProjection != null))
                startRecognitionInternal(mode)
            }
            ACTION_STOP_RECOGNITION -> {
                stopRecognitionInternal(emitStopped = true)
            }
            ACTION_SHOW_FLOATING -> {
                val mode = intent.getStringExtra(EXTRA_MODE) ?: currentMode
                currentMode = mode
                startForegroundWithType(wantProjection = (mediaProjection != null))
                showFloatingOverlay()
            }
            ACTION_HIDE_FLOATING -> {
                stopRecognitionInternal(emitStopped = false)
                hideFloatingOverlay()
                releaseMediaProjection()
                stopForegroundCompat()
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    private fun hasRecordAudioPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (nm.getNotificationChannel(CHANNEL_ID) == null) {
                val ch = NotificationChannel(
                    CHANNEL_ID,
                    "享乐 · 听歌识曲",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "悬浮识曲与本机音频捕获服务"
                    setShowBadge(false)
                }
                nm.createNotificationChannel(ch)
            }
        }
    }

    private fun buildNotification(text: String): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(
            this,
            202618,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("享乐 · 听歌识曲")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentIntent(pi)
            .setOngoing(true)
            .build()
    }

    private fun startForegroundWithType(wantProjection: Boolean) {
        val hasMicPerm = hasRecordAudioPermission()
        val notif = buildNotification(
            if (wantProjection) "已就绪：支持本机音频内录与麦克风听歌识曲" else "听歌识曲服务运行中"
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            var fgsType = 0
            if (wantProjection) {
                fgsType = fgsType or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            }
            if (hasMicPerm && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                fgsType = fgsType or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            } else if (fgsType == 0 && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                fgsType = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            }
            try {
                if (fgsType != 0) {
                    startForeground(NOTIFICATION_ID, notif, fgsType)
                } else {
                    startForeground(NOTIFICATION_ID, notif)
                }
            } catch (e: Throwable) {
                Log.w(TAG, "startForeground typed fallback: ${e.message}")
                try {
                    if (hasMicPerm && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        startForeground(NOTIFICATION_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
                    } else {
                        startForeground(NOTIFICATION_ID, notif)
                    }
                } catch (_: Throwable) {}
            }
        } else {
            startForeground(NOTIFICATION_ID, notif)
        }
    }

    private fun stopForegroundCompat() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Throwable) {}
    }

    private fun initMediaProjection(resultCode: Int, data: Intent?) {
        if (resultCode != Activity.RESULT_OK || data == null) {
            hasActiveProjection = false
            emitEvent(
                mapOf(
                    "state" to "error",
                    "error" to "未授予本机音频捕获权限",
                    "mode" to currentMode,
                    "floatingVisible" to isFloatingVisible
                )
            )
            return
        }
        releaseMediaProjection()
        try {
            val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            val mp = mpm.getMediaProjection(resultCode, data)
            mp?.registerCallback(object : MediaProjection.Callback() {
                override fun onStop() {
                    hasActiveProjection = false
                    mediaProjection = null
                    if (isRecognizingNow && currentMode == "internal") {
                        stopRecognitionInternal(emitStopped = true)
                    }
                    updateOverlayUi(
                        "内录授权已结束",
                        "点「开始识曲」可一键重新授权内录，或切麦克风识曲",
                        0.0,
                        showPlay = false
                    )
                    emitEvent(
                        mapOf(
                            "state" to "projection_ready",
                            "mode" to currentMode,
                            "hasMediaProjection" to false,
                            "floatingVisible" to isFloatingVisible
                        )
                    )
                }
            }, mainHandler)
            mediaProjection = mp
            hasActiveProjection = mp != null
            emitEvent(
                mapOf(
                    "state" to "projection_ready",
                    "mode" to "internal",
                    "hasMediaProjection" to hasActiveProjection,
                    "floatingVisible" to isFloatingVisible
                )
            )
        } catch (e: Throwable) {
            hasActiveProjection = false
            emitEvent(
                mapOf(
                    "state" to "error",
                    "error" to "初始化本机内录失败：${e.message}",
                    "mode" to currentMode,
                    "floatingVisible" to isFloatingVisible
                )
            )
        }
    }

    private fun releaseMediaProjection() {
        try {
            mediaProjection?.stop()
        } catch (_: Throwable) {}
        mediaProjection = null
        hasActiveProjection = false
    }

    private fun requestProjectionViaActivity(autoStart: Boolean) {
        try {
            val launchIntent = Intent(this, MainActivity::class.java).apply {
                action = ACTION_REQUEST_PROJECTION_FROM_OVERLAY
                putExtra(EXTRA_AUTO_START, autoStart)
                putExtra(EXTRA_SHOW_FLOATING, isFloatingVisible)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            startActivity(launchIntent)
        } catch (e: Throwable) {
            emitError("请在《享乐》内重新授权本机音频捕获：${e.message}")
        }
    }

    @SuppressLint("MissingPermission")
    private fun openInternalRecorder(): OpenedRecorder? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val mp = mediaProjection ?: return null
        val captureCfg = try {
            AudioPlaybackCaptureConfiguration.Builder(mp)
                .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                .addMatchingUsage(AudioAttributes.USAGE_GAME)
                .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                .build()
        } catch (e: Throwable) {
            Log.e(TAG, "AudioPlaybackCaptureConfiguration failed", e)
            return null
        }
        for (rate in intArrayOf(16000, 48000)) {
            val minBuf = AudioRecord.getMinBufferSize(
                rate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            ).coerceAtLeast(4096)
            val rec = try {
                val fmt = AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(rate)
                    .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                    .build()
                AudioRecord.Builder()
                    .setAudioFormat(fmt)
                    .setBufferSizeInBytes(minBuf * 2)
                    .setAudioPlaybackCaptureConfig(captureCfg)
                    .build()
            } catch (e: Throwable) {
                Log.w(TAG, "openInternalRecorder($rate) failed: ${e.message}")
                null
            }
            if (rec != null && rec.state == AudioRecord.STATE_INITIALIZED) {
                return OpenedRecorder(rec, rate, "internal")
            }
            try { rec?.release() } catch (_: Throwable) {}
        }
        return null
    }

    @SuppressLint("MissingPermission")
    private fun openMicrophoneRecorder(): OpenedRecorder? {
        // 优先使用 VOICE_RECOGNITION：Android CDD 规范要求该音源保持平坦音乐频响、不施加通话切高频降噪，且拥有正常麦克风前级增益
        val sources = intArrayOf(
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
            MediaRecorder.AudioSource.MIC
        )
        for (src in sources) {
            for (rate in intArrayOf(16000, 48000)) {
                val minBuf = AudioRecord.getMinBufferSize(
                    rate,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT
                ).coerceAtLeast(4096)
                val rec = try {
                    AudioRecord(
                        src,
                        rate,
                        AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT,
                        minBuf * 2
                    )
                } catch (e: Throwable) {
                    Log.w(TAG, "openMicrophoneRecorder(src=$src, rate=$rate) failed: ${e.message}")
                    null
                }
                if (rec != null && rec.state == AudioRecord.STATE_INITIALIZED) {
                    return OpenedRecorder(rec, rate, "mic")
                }
                try { rec?.release() } catch (_: Throwable) {}
            }
        }
        return null
    }

    @SuppressLint("MissingPermission")
    private fun startRecognitionInternal(mode: String, fromOverlayTap: Boolean = false) {
        if (isRecognizingNow) {
            stopRecognitionInternal(emitStopped = false)
        }
        if (!hasRecordAudioPermission()) {
            emitError("尚未授予麦克风/音频采集权限，请在《享乐》中点击识曲完成授权")
            if (fromOverlayTap) {
                requestProjectionViaActivity(autoStart = true)
            }
            return
        }
        if (mode == "internal") {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                emitError("本机内录识曲需要 Android 10 及以上系统，请切换为麦克风识曲")
                return
            }
            if (mediaProjection == null) {
                if (fromOverlayTap) {
                    updateOverlayUi("正在申请内录权限…", "请在系统弹窗中点击「立即开始」", 0.0, showPlay = false)
                    requestProjectionViaActivity(autoStart = true)
                } else {
                    emitError("尚未授权本机音频捕获，请先允许录制本机音频")
                }
                return
            }
        }

        val myEpoch = sessionEpoch.incrementAndGet()
        currentMode = mode
        lastMatchedResult = null
        stopFlag.set(false)
        isRecognizingNow = true

        val modeLabel = if (mode == "internal") "本机音频内录" else "麦克风听音"
        emitEvent(
            mapOf(
                "state" to "listening",
                "mode" to mode,
                "level" to 0.0,
                "elapsedSec" to 0,
                "floatingVisible" to isFloatingVisible
            )
        )
        updateOverlayUi("正在$modeLabel…", "请保持音乐正常播放，约 3~5 秒出结果", 0.15, showPlay = false)

        captureExecutor.execute {
            runCaptureAndMatchLoop(mode, myEpoch)
        }
    }

    @SuppressLint("MissingPermission")
    private fun runCaptureAndMatchLoop(initialMode: String, myEpoch: Int) {
        val targetRate = ShazamSignatureGenerator.SAMPLE_RATE
        val maxSeconds = 11
        val maxSamples = targetRate * maxSeconds
        val collected = ShortArray(maxSamples)
        var totalRead16k = 0

        var activeMode = initialMode
        var opened: OpenedRecorder? = if (activeMode == "internal") {
            openInternalRecorder() ?: openMicrophoneRecorder()?.also {
                activeMode = "mic"
                Log.w(TAG, "Internal recorder unavailable, auto-fell back to microphone")
            }
        } else {
            openMicrophoneRecorder()
        }

        if (opened == null) {
            if (myEpoch == sessionEpoch.get()) {
                emitError("音频采集初始化失败，请检查麦克风或本机内录权限")
                isRecognizingNow = false
            }
            return
        }

        var audioRecord = opened.record
        var captureRate = opened.captureRateHz
        var captureStartMs = System.currentTimeMillis()
        var switchedSilentInternalToMic = false

        val matchedFlag = AtomicBoolean(false)
        val terminalEmitted = AtomicBoolean(false)
        val lastNetworkError = AtomicReference("")
        val inFlightLatchLock = Any()
        var activeNetRequests = 0
        val allNetDoneLatch = CountDownLatch(1)

        // 4 轮渐进式识别窗口：副歌清晰片段最快 2.8s 即可秒出结果
        val attemptThresholds = intArrayOf(
            (targetRate * 2.8).toInt(),
            (targetRate * 5.2).toInt(),
            (targetRate * 7.8).toInt(),
            (targetRate * 10.2).toInt()
        )
        var nextAttemptIdx = 0
        var lastUiEmitMs = 0L
        var maxObservedLevel = 0.0
        var maxRawPeak = 0

        fun emitMatchSuccess(res: ShazamSignatureGenerator.RecognitionMatch, effectiveCaptureStartMs: Long) {
            if (myEpoch != sessionEpoch.get()) return
            if (!matchedFlag.compareAndSet(false, true)) return
            terminalEmitted.set(true)
            stopFlag.set(true)
            val nowMatchedMs = System.currentTimeMillis()
            val livePosSec = if (res.offsetSec >= 0.0) {
                (res.offsetSec + (nowMatchedMs - effectiveCaptureStartMs) / 1000.0).toInt().coerceAtLeast(0)
            } else -1
            val posLabel = if (livePosSec >= 0) {
                String.format(" · 约 %02d:%02d", livePosSec / 60, livePosSec % 60)
            } else ""
            val resultMap = mapOf(
                "state" to "matched",
                "mode" to activeMode,
                "title" to res.title,
                "artist" to res.artist,
                "album" to res.album,
                "coverUrl" to res.coverUrl,
                "shazamKey" to res.shazamKey,
                "offsetSec" to res.offsetSec,
                "captureStartMs" to effectiveCaptureStartMs,
                "matchedAtMs" to nowMatchedMs,
                "floatingVisible" to isFloatingVisible
            )
            lastMatchedResult = resultMap
            isRecognizingNow = false
            emitEvent(resultMap)
            updateOverlayUi(
                "♪ ${res.title}",
                (if (res.artist.isNotEmpty()) res.artist else "识别成功") + posLabel,
                0.0,
                showPlay = true,
                hasOffset = res.offsetSec >= 0.0
            )
        }

        try {
            audioRecord.startRecording()
            var rawChunk = ShortArray(if (captureRate == 48000) 6144 else 2048)

            while (!stopFlag.get() &&
                myEpoch == sessionEpoch.get() &&
                !matchedFlag.get() &&
                !terminalEmitted.get() &&
                totalRead16k < maxSamples
            ) {
                val nRaw = audioRecord.read(rawChunk, 0, rawChunk.size)
                if (nRaw <= 0) {
                    Thread.sleep(18)
                    continue
                }

                // 若以 48kHz 采样，执行 3:1 均值抗混叠降采样至 16kHz
                val chunk16k: ShortArray
                val n16k: Int
                if (captureRate == 48000) {
                    val triples = nRaw / 3
                    if (triples <= 0) continue
                    chunk16k = ShortArray(triples)
                    for (i in 0 until triples) {
                        val b = i * 3
                        val avg = (rawChunk[b].toInt() + rawChunk[b + 1].toInt() + rawChunk[b + 2].toInt()) / 3
                        chunk16k[i] = avg.coerceIn(-32768, 32767).toShort()
                    }
                    n16k = triples
                } else {
                    chunk16k = rawChunk
                    n16k = nRaw
                }

                val copyCount = minOf(n16k, maxSamples - totalRead16k)
                if (copyCount <= 0) break
                System.arraycopy(chunk16k, 0, collected, totalRead16k, copyCount)
                totalRead16k += copyCount

                for (i in 0 until copyCount) {
                    val a = abs(chunk16k[i].toInt())
                    if (a > maxRawPeak) maxRawPeak = a
                }
                val level = ShazamSignatureGenerator.computeNormalizedLevel(chunk16k, copyCount)
                if (level > maxObservedLevel) maxObservedLevel = level

                // 智能防黑屏静音保护：若内录模式前 1.8 秒完全静音（如目标 App 设置了 ALLOW_CAPTURE_BY_NONE 禁止内录），
                // 自动无缝热切至麦克风继续采集外放声音，无需用户手动重切再等 10 秒！
                if (activeMode == "internal" &&
                    !switchedSilentInternalToMic &&
                    totalRead16k >= (targetRate * 1.8).toInt() &&
                    maxRawPeak <= 10 &&
                    hasRecordAudioPermission()
                ) {
                    switchedSilentInternalToMic = true
                    val micFallback = openMicrophoneRecorder()
                    if (micFallback != null) {
                        Log.i(TAG, "Internal capture returned digital silence (app blocks capture); switching to MIC")
                        try { audioRecord.stop() } catch (_: Throwable) {}
                        try { audioRecord.release() } catch (_: Throwable) {}
                        audioRecord = micFallback.record
                        captureRate = micFallback.captureRateHz
                        activeMode = "mic"
                        rawChunk = ShortArray(if (captureRate == 48000) 6144 else 2048)
                        totalRead16k = 0
                        nextAttemptIdx = 0
                        maxObservedLevel = 0.0
                        maxRawPeak = 0
                        captureStartMs = System.currentTimeMillis()
                        audioRecord.startRecording()
                        updateOverlayUi(
                            "已自动切换麦克风听音…",
                            "当前应用限制系统内录，正通过麦克风识别外放音乐",
                            0.12,
                            showPlay = false
                        )
                        continue
                    }
                }

                val nowMs = System.currentTimeMillis()
                if (!terminalEmitted.get() && !matchedFlag.get() && nowMs - lastUiEmitMs >= 110L) {
                    lastUiEmitMs = nowMs
                    val elapsedSec = totalRead16k / targetRate
                    emitEvent(
                        mapOf(
                            "state" to "listening",
                            "mode" to activeMode,
                            "level" to level,
                            "elapsedSec" to elapsedSec,
                            "floatingVisible" to isFloatingVisible
                        )
                    )
                    val modeText = if (activeMode == "internal") {
                        "正在识别本机音频"
                    } else if (switchedSilentInternalToMic) {
                        "自动麦克风补位识曲"
                    } else {
                        "正在听音识曲"
                    }
                    updateOverlayUi(
                        "$modeText (${elapsedSec}s)",
                        if (level < 0.008 && elapsedSec >= 2) "声音较轻，请确保音乐正在播放" else "实时提取声纹星座特征中…",
                        level,
                        showPlay = false
                    )
                }

                if (nextAttemptIdx < attemptThresholds.size && totalRead16k >= attemptThresholds[nextAttemptIdx]) {
                    val snapshotLen = totalRead16k
                    val snapshot = collected.copyOf(snapshotLen)
                    val snapStartMs = captureStartMs
                    val isFinal = nextAttemptIdx == attemptThresholds.size - 1
                    nextAttemptIdx++
                    if (isFinal) {
                        break
                    }
                    synchronized(inFlightLatchLock) {
                        activeNetRequests++
                    }
                    netExecutor.execute {
                        try {
                            if (!stopFlag.get() && !matchedFlag.get() && myEpoch == sessionEpoch.get()) {
                                val sigPayload = ShazamSignatureGenerator.generateSignaturePayload(snapshot, snapshotLen)
                                if (sigPayload != null && !stopFlag.get() && !matchedFlag.get()) {
                                    val res = ShazamSignatureGenerator.recognizeSignature(
                                        sigPayload.uri,
                                        sigPayload.sampleMs
                                    )
                                    if (res.matched) {
                                        val effectiveStart = snapStartMs +
                                            (sigPayload.trimmedStartSamples * 1000L / targetRate)
                                        emitMatchSuccess(res, effectiveStart)
                                    } else if (res.error.isNotEmpty()) {
                                        lastNetworkError.set(res.error)
                                    }
                                }
                            }
                        } finally {
                            synchronized(inFlightLatchLock) {
                                activeNetRequests--
                                if (activeNetRequests <= 0 && stopFlag.get()) {
                                    allNetDoneLatch.countDown()
                                }
                            }
                        }
                    }
                }
            }

            try { audioRecord.stop() } catch (_: Throwable) {}

            // 同步执行最终完整窗口比对，并等待前序在途识别请求收尾，绝不丢弃任何一轮命中
            if (!stopFlag.get() && myEpoch == sessionEpoch.get() && !matchedFlag.get() && !terminalEmitted.get()) {
                val finalLen = totalRead16k
                val finalBuf = collected.copyOf(finalLen)
                val sigPayload = ShazamSignatureGenerator.generateSignaturePayload(finalBuf, finalLen)
                val res = if (sigPayload != null) {
                    ShazamSignatureGenerator.recognizeSignature(sigPayload.uri, sigPayload.sampleMs)
                } else {
                    ShazamSignatureGenerator.RecognitionMatch(matched = false)
                }
                if (res.matched && sigPayload != null) {
                    val effectiveStart = captureStartMs + (sigPayload.trimmedStartSamples * 1000L / targetRate)
                    emitMatchSuccess(res, effectiveStart)
                } else {
                    if (res.error.isNotEmpty()) {
                        lastNetworkError.set(res.error)
                    }
                    // 若前序并发请求仍在返回途中，最多等待 1.5s，避免第 7.8s 的命中在 100ms 后返回却被 no_match 抢先覆盖
                    val waitStart = System.currentTimeMillis()
                    while (!matchedFlag.get() && !stopFlag.get() && System.currentTimeMillis() - waitStart < 1500L) {
                        val pending = synchronized(inFlightLatchLock) { activeNetRequests }
                        if (pending <= 0) break
                        Thread.sleep(60)
                    }
                    if (!matchedFlag.get() &&
                        !stopFlag.get() &&
                        myEpoch == sessionEpoch.get() &&
                        terminalEmitted.compareAndSet(false, true)
                    ) {
                        isRecognizingNow = false
                        val netErr = lastNetworkError.get()
                        val errMsg = when {
                            netErr.isNotEmpty() -> netErr
                            maxRawPeak <= 25 || maxObservedLevel < 0.005 -> {
                                if (initialMode == "internal") {
                                    "未检测到音频信号（如戴耳机且目标应用禁止内录，请外放使用麦克风识曲）"
                                } else {
                                    "环境声音过小，请靠近音源或调高音量重试"
                                }
                            }
                            else -> "未识别到匹配曲目，请换到人声/副歌高潮段落再试（纯翻唱/伴奏改版可能无原曲声纹）"
                        }
                        emitEvent(
                            mapOf(
                                "state" to "no_match",
                                "mode" to activeMode,
                                "error" to errMsg,
                                "floatingVisible" to isFloatingVisible
                            )
                        )
                        updateOverlayUi("未识别到歌曲", errMsg, 0.0, showPlay = false)
                    }
                }
            }
        } catch (e: Throwable) {
            Log.e(TAG, "runCaptureAndMatchLoop error", e)
            if (myEpoch == sessionEpoch.get() && !matchedFlag.get() && terminalEmitted.compareAndSet(false, true)) {
                isRecognizingNow = false
                emitError("音频采集中断：${e.message}")
            }
        } finally {
            allNetDoneLatch.countDown()
            try { audioRecord.stop() } catch (_: Throwable) {}
            try { audioRecord.release() } catch (_: Throwable) {}
            if (myEpoch == sessionEpoch.get()) {
                isRecognizingNow = false
            }
        }
    }

    private fun stopRecognitionInternal(emitStopped: Boolean) {
        sessionEpoch.incrementAndGet()
        stopFlag.set(true)
        isRecognizingNow = false
        if (emitStopped) {
            emitEvent(
                mapOf(
                    "state" to "stopped",
                    "mode" to currentMode,
                    "floatingVisible" to isFloatingVisible
                )
            )
            updateOverlayUi(
                "享乐 · 悬浮识曲",
                if (currentMode == "internal") "点「开始」识别本机正在播放的音频" else "点「开始」通过麦克风听歌识曲",
                0.0,
                showPlay = false
            )
        }
    }

    private fun emitError(msg: String) {
        emitEvent(
            mapOf(
                "state" to "error",
                "mode" to currentMode,
                "error" to msg,
                "floatingVisible" to isFloatingVisible
            )
        )
        updateOverlayUi("识曲提示", msg, 0.0, showPlay = false)
    }

    private fun emitEvent(map: Map<String, Any>) {
        mainHandler.post {
            onEvent?.invoke(map)
        }
    }

    private fun dp(v: Float): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, resources.displayMetrics).roundToInt()

    private fun showFloatingOverlay() {
        mainHandler.post {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !Settings.canDrawOverlays(this)) {
                emitError("请先授予《享乐》悬浮窗权限")
                return@post
            }
            if (overlayRoot != null) {
                isFloatingVisible = true
                updateOverlayUi(
                    if (isRecognizingNow) "正在识别…" else "享乐 · 悬浮识曲",
                    if (currentMode == "internal") "点「开始」识别本机正在播放的音频" else "点「开始」通过麦克风听歌识曲",
                    0.0,
                    showPlay = lastMatchedResult != null
                )
                emitEvent(mapOf("state" to "floating_changed", "floatingVisible" to true, "mode" to currentMode))
                return@post
            }

            val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
            windowManager = wm

            val root = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(12f), dp(10f), dp(12f), dp(10f))
                background = GradientDrawable().apply {
                    setColor(0xEE0D1B2A.toInt())
                    cornerRadius = dp(18f).toFloat()
                    setStroke(dp(1f), 0x663BF58A)
                }
            }

            val headerRow = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            val badge = TextView(this).apply {
                text = "● 悬浮识曲"
                setTextColor(0xFF3BF58A.toInt())
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                setTypeface(null, Typeface.BOLD)
            }
            statusBadgeTv = badge
            headerRow.addView(badge, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))

            val modeToggle = TextView(this).apply {
                text = if (currentMode == "internal") "本机内录" else "麦克风"
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
                setPadding(dp(7f), dp(3f), dp(7f), dp(3f))
                background = GradientDrawable().apply {
                    setColor(0x28FFFFFF)
                    cornerRadius = dp(999f).toFloat()
                }
                setOnClickListener {
                    if (isRecognizingNow) return@setOnClickListener
                    currentMode = if (currentMode == "internal") "mic" else "internal"
                    text = if (currentMode == "internal") "本机内录" else "麦克风"
                    updateOverlayUi(
                        "享乐 · 悬浮识曲",
                        if (currentMode == "internal") "点「开始」识别本机正在播放的音频" else "点「开始」通过麦克风听歌识曲",
                        0.0,
                        showPlay = false
                    )
                    emitEvent(mapOf("state" to "floating_changed", "floatingVisible" to true, "mode" to currentMode))
                }
            }
            modeBtn = modeToggle
            headerRow.addView(modeToggle)

            val closeBtn = TextView(this).apply {
                text = " ✕ "
                setTextColor(0xCCFFFFFF.toInt())
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                setPadding(dp(6f), dp(2f), dp(2f), dp(2f))
                setOnClickListener {
                    stopRecognitionInternal(emitStopped = false)
                    hideFloatingOverlay()
                    releaseMediaProjection()
                    stopForegroundCompat()
                    stopSelf()
                }
            }
            headerRow.addView(closeBtn)
            root.addView(headerRow)

            val title = TextView(this).apply {
                text = "享乐 · 悬浮识曲"
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
                setTypeface(null, Typeface.BOLD)
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                setPadding(0, dp(5f), 0, dp(1f))
            }
            titleTv = title
            root.addView(title)

            val sub = TextView(this).apply {
                text = if (currentMode == "internal") "点「开始」识别本机正在播放的音频" else "点「开始」通过麦克风听歌识曲"
                setTextColor(0xB8E2EEF8.toInt())
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                maxLines = 2
                ellipsize = TextUtils.TruncateAt.END
            }
            subtitleTv = sub
            root.addView(sub)

            val barTrack = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                background = GradientDrawable().apply {
                    setColor(0x26FFFFFF)
                    cornerRadius = dp(999f).toFloat()
                }
            }
            val barFill = View(this).apply {
                background = GradientDrawable().apply {
                    setColor(0xFF3BF58A.toInt())
                    cornerRadius = dp(999f).toFloat()
                }
            }
            levelBarFill = barFill
            barTrack.addView(barFill, LinearLayout.LayoutParams(0, dp(4f)))
            val trackLp = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(4f)).apply {
                topMargin = dp(7f)
                bottomMargin = dp(8f)
            }
            root.addView(barTrack, trackLp)

            val btnRow = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }

            val startStopBtn = TextView(this).apply {
                text = "开始识曲"
                gravity = Gravity.CENTER
                setTextColor(0xFF0A1422.toInt())
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
                setTypeface(null, Typeface.BOLD)
                setPadding(dp(12f), dp(6f), dp(12f), dp(6f))
                background = GradientDrawable().apply {
                    setColor(0xFF3BF58A.toInt())
                    cornerRadius = dp(999f).toFloat()
                }
                setOnClickListener {
                    if (isRecognizingNow) {
                        stopRecognitionInternal(emitStopped = true)
                    } else {
                        startRecognitionInternal(currentMode, fromOverlayTap = true)
                    }
                }
            }
            actionBtn = startStopBtn
            btnRow.addView(startStopBtn, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))

            val syncBtn = TextView(this).apply {
                text = "▶ 同步进度"
                gravity = Gravity.CENTER
                visibility = View.GONE
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                setTypeface(null, Typeface.BOLD)
                setPadding(dp(8f), dp(6f), dp(8f), dp(6f))
                background = GradientDrawable().apply {
                    setColor(0xFF0EA5E9.toInt())
                    cornerRadius = dp(999f).toFloat()
                }
                setOnClickListener {
                    val matched = lastMatchedResult?.toMutableMap() ?: return@setOnClickListener
                    matched["syncProgress"] = true
                    val launchIntent = Intent(this@SongRecognitionService, MainActivity::class.java).apply {
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                    }
                    startActivity(launchIntent)
                    mainHandler.postDelayed({
                        onPlayRecognizedSong?.invoke(matched)
                    }, 320)
                }
            }
            playSyncBtn = syncBtn
            val syncLp = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginStart = dp(6f)
            }
            btnRow.addView(syncBtn, syncLp)

            val playBtn = TextView(this).apply {
                text = "从头播"
                gravity = Gravity.CENTER
                visibility = View.GONE
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                setTypeface(null, Typeface.BOLD)
                setPadding(dp(8f), dp(6f), dp(8f), dp(6f))
                background = GradientDrawable().apply {
                    setColor(0x33FFFFFF)
                    cornerRadius = dp(999f).toFloat()
                }
                setOnClickListener {
                    val matched = lastMatchedResult?.toMutableMap() ?: return@setOnClickListener
                    matched["syncProgress"] = false
                    val launchIntent = Intent(this@SongRecognitionService, MainActivity::class.java).apply {
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                    }
                    startActivity(launchIntent)
                    mainHandler.postDelayed({
                        onPlayRecognizedSong?.invoke(matched)
                    }, 320)
                }
            }
            playResultBtn = playBtn
            val playLp = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                marginStart = dp(6f)
            }
            btnRow.addView(playBtn, playLp)
            root.addView(btnRow)

            val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            } else {
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE
            }
            val lp = WindowManager.LayoutParams(
                dp(264f),
                WindowManager.LayoutParams.WRAP_CONTENT,
                type,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT
            ).apply {
                gravity = Gravity.TOP or Gravity.START
                x = dp(18f)
                y = dp(160f)
            }

            val touchSlop = ViewConfiguration.get(this).scaledTouchSlop
            var downRawX = 0f
            var downRawY = 0f
            var startX = 0
            var startY = 0
            var moved = false
            root.setOnTouchListener { _, ev ->
                when (ev.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        downRawX = ev.rawX
                        downRawY = ev.rawY
                        startX = lp.x
                        startY = lp.y
                        moved = false
                        false
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = (ev.rawX - downRawX).roundToInt()
                        val dy = (ev.rawY - downRawY).roundToInt()
                        if (abs(dx) > touchSlop || abs(dy) > touchSlop) {
                            moved = true
                            lp.x = startX + dx
                            lp.y = startY + dy
                            try { wm.updateViewLayout(root, lp) } catch (_: Throwable) {}
                            true
                        } else {
                            false
                        }
                    }
                    MotionEvent.ACTION_UP -> moved
                    else -> false
                }
            }

            try {
                wm.addView(root, lp)
                overlayRoot = root
                overlayParams = lp
                isFloatingVisible = true
                emitEvent(mapOf("state" to "floating_changed", "floatingVisible" to true, "mode" to currentMode))
            } catch (e: Throwable) {
                isFloatingVisible = false
                emitError("无法显示悬浮识曲窗：${e.message}")
            }
        }
    }

    private fun updateOverlayUi(
        title: String,
        subtitle: String,
        level: Double,
        showPlay: Boolean,
        hasOffset: Boolean = false
    ) {
        mainHandler.post {
            if (overlayRoot == null) return@post
            titleTv?.text = title
            subtitleTv?.text = subtitle
            modeBtn?.text = if (currentMode == "internal") "本机内录" else "麦克风"
            statusBadgeTv?.text = when {
                isRecognizingNow -> "● 识别中"
                showPlay -> "✓ 已识别到歌曲"
                else -> "● 悬浮识曲"
            }
            actionBtn?.text = if (isRecognizingNow) "停止" else (if (showPlay) "再识" else "开始识曲")
            playSyncBtn?.visibility = if (showPlay && hasOffset) View.VISIBLE else View.GONE
            playResultBtn?.text = if (showPlay && hasOffset) "从头播" else "▶ 享乐播放"
            playResultBtn?.visibility = if (showPlay) View.VISIBLE else View.GONE
            levelBarFill?.let { bar ->
                val parentW = (bar.parent as? View)?.width ?: dp(200f)
                val targetW = (parentW * level.coerceIn(0.0, 1.0)).roundToInt()
                val p = bar.layoutParams
                if (p.width != targetW) {
                    p.width = targetW
                    bar.layoutParams = p
                }
            }
        }
    }

    private fun hideFloatingOverlay() {
        mainHandler.post {
            val root = overlayRoot
            if (root != null) {
                try { windowManager?.removeView(root) } catch (_: Throwable) {}
            }
            overlayRoot = null
            overlayParams = null
            statusBadgeTv = null
            titleTv = null
            subtitleTv = null
            levelBarFill = null
            actionBtn = null
            modeBtn = null
            playSyncBtn = null
            playResultBtn = null
            isFloatingVisible = false
            emitEvent(mapOf("state" to "floating_changed", "floatingVisible" to false, "mode" to currentMode))
        }
    }

    override fun onDestroy() {
        stopRecognitionInternal(emitStopped = false)
        hideFloatingOverlay()
        releaseMediaProjection()
        captureExecutor.shutdownNow()
        netExecutor.shutdownNow()
        super.onDestroy()
    }
}
