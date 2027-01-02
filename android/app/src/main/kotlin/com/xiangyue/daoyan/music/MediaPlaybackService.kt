package com.xiangyue.daoyan.music

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.media.MediaMetadata
import android.media.MediaMetadataRetriever
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.widget.RemoteViews
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * 《享乐》Android 原生系统通知栏媒体播放控制服务：
 * - 基于 MediaSession + Notification.MediaStyle，完整适配 Android 11+ / HyperOS 系统媒体中心卡片
 * - 完整 5 键播控：循环模式、上一首、播放/暂停、下一首、桌面歌词开关
 * - 实时联动刷新多尺寸桌面小部件（4×1 / 4×2 / 2×2）
 */
class MediaPlaybackService : Service() {
    companion object {
        private const val TAG = "XiangYueMediaNotif"
        const val CHANNEL_ID = "xiangyue_media_playback_v2"
        const val NOTIFICATION_ID = 202609

        const val ACTION_UPDATE = "com.xiangyue.daoyan.music.action.UPDATE"
        const val ACTION_UPDATE_LYRIC = "com.xiangyue.daoyan.music.action.UPDATE_LYRIC"
        const val ACTION_CLEAR = "com.xiangyue.daoyan.music.action.CLEAR"
        const val ACTION_PREVIOUS = "com.xiangyue.daoyan.music.action.PREVIOUS"
        const val ACTION_TOGGLE = "com.xiangyue.daoyan.music.action.TOGGLE"
        const val ACTION_NEXT = "com.xiangyue.daoyan.music.action.NEXT"
        const val ACTION_CYCLE_LOOP = "com.xiangyue.daoyan.music.action.CYCLE_LOOP"
        const val ACTION_TOGGLE_DESKTOP_LYRICS = "com.xiangyue.daoyan.music.action.TOGGLE_DESKTOP_LYRICS"
        const val CUSTOM_ACTION_CYCLE_LOOP = "com.xiangyue.daoyan.music.custom.CYCLE_LOOP"
        const val CUSTOM_ACTION_TOGGLE_DESKTOP_LYRICS = "com.xiangyue.daoyan.music.custom.TOGGLE_DESKTOP_LYRICS"

        const val EXTRA_SONG_ID = "songId"
        const val EXTRA_TITLE = "title"
        const val EXTRA_ARTIST = "artist"
        const val EXTRA_COVER_URI = "coverUri"
        const val EXTRA_AUDIO_URI = "audioUri"
        const val EXTRA_IS_PLAYING = "isPlaying"
        const val EXTRA_POSITION_MS = "positionMs"
        const val EXTRA_DURATION_MS = "durationMs"
        const val EXTRA_LOOP_MODE = "loopMode"
        const val EXTRA_LYRIC_PRIMARY = "lyricPrimary"
        const val EXTRA_LYRIC_SECONDARY = "lyricSecondary"
        const val EXTRA_BLUETOOTH_LYRICS = "bluetoothLyricsEnabled"
        const val EXTRA_DESKTOP_LYRICS = "desktopLyricsEnabled"

        @Volatile
        var onMediaAction: ((action: String, seekMs: Long?) -> Unit)? = null
    }

    private lateinit var mediaSession: MediaSession
    private lateinit var notificationManager: NotificationManager
    private val mainHandler = Handler(Looper.getMainLooper())
    private val artworkExecutor = Executors.newSingleThreadExecutor()

    private var currentSongId: String = ""
    private var currentTitle: String = "享乐"
    private var currentArtist: String = ""
    private var currentCoverKey: String = ""
    private var currentArtwork: Bitmap? = null
    private var isPlaying: Boolean = false
    private var currentPositionMs: Long = 0L
    private var currentDurationMs: Long = 0L
    private var currentLoopMode: String = "sequence"
    private var bluetoothLyricsEnabled: Boolean = false
    private var desktopLyricsEnabled: Boolean = false
    private var currentLyricPrimary: String = ""
    private var currentLyricSecondary: String = ""
    private var useHuaweiCustomNotification: Boolean = false
    private var loggedNotifModeOnce: Boolean = false

    private fun detectHuaweiLikeDevice(): Boolean {
        val brand = (Build.BRAND ?: "").lowercase()
        val manufacturer = (Build.MANUFACTURER ?: "").lowercase()
        if (brand.contains("huawei") || manufacturer.contains("huawei") ||
            brand.contains("honor") || manufacturer.contains("honor")
        ) {
            return true
        }
        return try {
            val sp = Class.forName("android.os.SystemProperties")
            val getMethod = sp.getMethod("get", String::class.java, String::class.java)
            val emui = (getMethod.invoke(null, "ro.build.version.emui", "") as? String).orEmpty()
            val harmony = (getMethod.invoke(null, "hw_sc.build.platform.version", "") as? String).orEmpty()
            emui.isNotBlank() || harmony.isNotBlank()
        } catch (_: Throwable) {
            false
        }
    }

    private fun buildOpenAppPendingIntent(): PendingIntent {
        val openAppIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            this,
            100,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    override fun onCreate() {
        super.onCreate()
        notificationManager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        useHuaweiCustomNotification = detectHuaweiLikeDevice()
        ensureNotificationChannel()

        mediaSession = MediaSession(this, "XiangYueMediaSession").apply {
            @Suppress("DEPRECATION")
            setFlags(
                MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or
                    MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS
            )
            setSessionActivity(buildOpenAppPendingIntent())
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() {
                    onMediaAction?.invoke("play", null)
                }

                override fun onPause() {
                    onMediaAction?.invoke("pause", null)
                }

                override fun onSkipToPrevious() {
                    onMediaAction?.invoke("previous", null)
                }

                override fun onSkipToNext() {
                    onMediaAction?.invoke("next", null)
                }

                override fun onSeekTo(pos: Long) {
                    currentPositionMs = pos.coerceAtLeast(0L)
                    updateSessionPlaybackState()
                    onMediaAction?.invoke("seek", currentPositionMs)
                }

                override fun onStop() {
                    onMediaAction?.invoke("stop", null)
                }

                override fun onCustomAction(action: String, extras: Bundle?) {
                    when (action) {
                        CUSTOM_ACTION_CYCLE_LOOP -> onMediaAction?.invoke("cycle_loop", null)
                        CUSTOM_ACTION_TOGGLE_DESKTOP_LYRICS -> onMediaAction?.invoke("toggle_desktop_lyrics", null)
                    }
                }
            })
            isActive = true
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_PREVIOUS -> {
                onMediaAction?.invoke("previous", null)
                return START_STICKY
            }
            ACTION_TOGGLE -> {
                onMediaAction?.invoke("toggle", null)
                return START_STICKY
            }
            ACTION_NEXT -> {
                onMediaAction?.invoke("next", null)
                return START_STICKY
            }
            ACTION_CYCLE_LOOP -> {
                onMediaAction?.invoke("cycle_loop", null)
                return START_STICKY
            }
            ACTION_TOGGLE_DESKTOP_LYRICS -> {
                onMediaAction?.invoke("toggle_desktop_lyrics", null)
                return START_STICKY
            }
            ACTION_CLEAR -> {
                clearAndStop()
                return START_NOT_STICKY
            }
            ACTION_UPDATE_LYRIC -> {
                val primary = intent.getStringExtra(EXTRA_LYRIC_PRIMARY)?.trim() ?: ""
                val secondary = intent.getStringExtra(EXTRA_LYRIC_SECONDARY)?.trim() ?: ""
                val title = intent.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() } ?: currentTitle
                val artist = intent.getStringExtra(EXTRA_ARTIST) ?: currentArtist
                val playing = intent.getBooleanExtra(EXTRA_IS_PLAYING, isPlaying)
                val btEnabled = intent.getBooleanExtra(EXTRA_BLUETOOTH_LYRICS, bluetoothLyricsEnabled)
                val desktopEnabled = intent.getBooleanExtra(EXTRA_DESKTOP_LYRICS, desktopLyricsEnabled)

                val btChanged = btEnabled != bluetoothLyricsEnabled ||
                    (btEnabled && (primary != currentLyricPrimary || title != currentTitle || artist != currentArtist))
                val desktopChanged = desktopEnabled != desktopLyricsEnabled
                val lyricChanged = primary != currentLyricPrimary
                currentTitle = title
                currentArtist = artist
                isPlaying = playing
                currentLyricPrimary = primary
                currentLyricSecondary = secondary
                bluetoothLyricsEnabled = btEnabled
                desktopLyricsEnabled = desktopEnabled

                if (btChanged) {
                    updateSessionMetadata()
                }
                if (desktopChanged) {
                    updateSessionPlaybackState()
                    postMediaNotification()
                } else if (lyricChanged && useHuaweiCustomNotification && currentSongId.isNotBlank()) {
                    postMediaNotification()
                }
                if (desktopChanged || lyricChanged) {
                    syncDesktopWidgets(updateArtwork = false)
                }
                return START_STICKY
            }
            ACTION_UPDATE -> {
                val songId = intent.getStringExtra(EXTRA_SONG_ID) ?: ""
                val title = intent.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() } ?: "享乐"
                val artist = intent.getStringExtra(EXTRA_ARTIST) ?: ""
                val coverUri = intent.getStringExtra(EXTRA_COVER_URI) ?: ""
                val audioUri = intent.getStringExtra(EXTRA_AUDIO_URI) ?: ""
                val playing = intent.getBooleanExtra(EXTRA_IS_PLAYING, false)
                val posMs = intent.getLongExtra(EXTRA_POSITION_MS, 0L).coerceAtLeast(0L)
                val durMs = intent.getLongExtra(EXTRA_DURATION_MS, 0L).coerceAtLeast(0L)
                val loopMode = intent.getStringExtra(EXTRA_LOOP_MODE)?.takeIf { it.isNotBlank() } ?: currentLoopMode
                val desktopEnabled = if (intent.hasExtra(EXTRA_DESKTOP_LYRICS)) {
                    intent.getBooleanExtra(EXTRA_DESKTOP_LYRICS, desktopLyricsEnabled)
                } else {
                    desktopLyricsEnabled
                }

                if (songId != currentSongId) {
                    currentLyricPrimary = ""
                    currentLyricSecondary = ""
                }
                currentSongId = songId
                currentTitle = title
                currentArtist = artist
                isPlaying = playing
                currentPositionMs = posMs
                currentDurationMs = durMs
                currentLoopMode = loopMode
                desktopLyricsEnabled = desktopEnabled

                val artKey = "$songId|$coverUri|$audioUri"
                val coverChanged = artKey != currentCoverKey
                if (coverChanged) {
                    currentCoverKey = artKey
                    currentArtwork = null
                    loadArtworkAsync(artKey, coverUri, audioUri)
                }

                updateSessionMetadata()
                updateSessionPlaybackState()
                postMediaNotification()
                syncDesktopWidgets(updateArtwork = coverChanged)
                if (desktopLyricsEnabled) {
                    DesktopLyricsOverlayManager.updateLyric(
                        context = applicationContext,
                        primary = currentLyricPrimary,
                        secondary = currentLyricSecondary,
                        lines = null,
                        activeIndex = null,
                        title = currentTitle,
                        artist = currentArtist,
                        isPlaying = isPlaying
                    )
                }
                return START_STICKY
            }
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        if (!isPlaying) {
            clearAndStop()
        }
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        try {
            mediaSession.isActive = false
            mediaSession.release()
        } catch (_: Exception) {}
        artworkExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun syncDesktopWidgets(updateArtwork: Boolean) {
        try {
            XiangYueWidgetUpdater.saveAndUpdateAll(
                context = applicationContext,
                title = currentTitle,
                artist = currentArtist,
                lyric = currentLyricPrimary,
                isPlaying = isPlaying,
                loopMode = currentLoopMode,
                desktopLyricsEnabled = desktopLyricsEnabled,
                artwork = currentArtwork,
                updateArtwork = updateArtwork
            )
        } catch (_: Throwable) {}
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "享乐播放控制",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "系统通知栏与锁屏音乐播放控制卡片（状态栏显示应用图标）"
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
                enableLights(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            notificationManager.createNotificationChannel(channel)
        }
    }

    private fun updateSessionMetadata() {
        val useBluetoothLyric = bluetoothLyricsEnabled && currentLyricPrimary.isNotBlank()
        val sessionTitle = if (useBluetoothLyric) currentLyricPrimary else currentTitle
        val sessionArtist = if (useBluetoothLyric) {
            if (currentArtist.isNotBlank()) "$currentTitle - $currentArtist" else currentTitle
        } else {
            currentArtist
        }
        val builder = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, sessionTitle)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, sessionArtist)
            .putString(MediaMetadata.METADATA_KEY_ALBUM, currentTitle)
            .putString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE, sessionTitle)
            .putString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE, sessionArtist)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, currentDurationMs)

        val art = currentArtwork ?: fallbackAppIcon()
        if (art != null) {
            builder.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, art)
            builder.putBitmap(MediaMetadata.METADATA_KEY_ART, art)
        }
        mediaSession.setMetadata(builder.build())
    }

    private fun updateSessionPlaybackState() {
        val actions = PlaybackState.ACTION_PLAY or
            PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_SKIP_TO_PREVIOUS or
            PlaybackState.ACTION_SKIP_TO_NEXT or
            PlaybackState.ACTION_SEEK_TO or
            PlaybackState.ACTION_STOP

        val stateCode = if (isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED
        val speed = if (isPlaying) 1.0f else 0.0f

        val loopIcon = when (currentLoopMode) {
            "singleLoop" -> R.drawable.ic_notif_loop_single
            "shuffle" -> R.drawable.ic_notif_loop_shuffle
            else -> R.drawable.ic_notif_loop_sequence
        }
        val loopTitle = when (currentLoopMode) {
            "singleLoop" -> "单曲循环"
            "shuffle" -> "随机播放"
            else -> "顺序播放"
        }
        val loopCustomAction = PlaybackState.CustomAction.Builder(
            CUSTOM_ACTION_CYCLE_LOOP,
            loopTitle,
            loopIcon
        ).build()

        val lyricsCustomAction = PlaybackState.CustomAction.Builder(
            CUSTOM_ACTION_TOGGLE_DESKTOP_LYRICS,
            if (desktopLyricsEnabled) "关闭桌面歌词" else "开启桌面歌词",
            if (desktopLyricsEnabled) R.drawable.ic_notif_lyrics_on else R.drawable.ic_notif_lyrics_off
        ).build()

        // Android 13+ / HyperOS / 华为播控中心读取 PlaybackState 的 CustomAction 槽位
        val state = PlaybackState.Builder()
            .setActions(actions)
            .setState(stateCode, currentPositionMs, speed, SystemClock.elapsedRealtime())
            .addCustomAction(loopCustomAction)
            .addCustomAction(lyricsCustomAction)
            .build()
        mediaSession.setPlaybackState(state)
    }

    private fun postMediaNotification() {
        val notification = buildNotification()
        if (!loggedNotifModeOnce) {
            loggedNotifModeOnce = true
            val enabled = runCatching { notificationManager.areNotificationsEnabled() }.getOrDefault(true)
            Log.i(
                TAG,
                "postMediaNotification: api=${Build.VERSION.SDK_INT}, brand=${Build.BRAND}, " +
                    "model=${Build.MODEL}, huaweiCustom=$useHuaweiCustomNotification, notifEnabled=$enabled"
            )
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (t: Throwable) {
            Log.w(TAG, "startForeground failed (${t.javaClass.simpleName}: ${t.message}), fallback to notify")
            try {
                notificationManager.notify(NOTIFICATION_ID, notification)
            } catch (e: Throwable) {
                Log.w(TAG, "notificationManager.notify fallback failed: ${e.message}")
            }
        }
    }

    private fun buildNotification(): Notification {
        val contentPendingIntent = buildOpenAppPendingIntent()

        val loopIcon = when (currentLoopMode) {
            "singleLoop" -> R.drawable.ic_notif_loop_single
            "shuffle" -> R.drawable.ic_notif_loop_shuffle
            else -> R.drawable.ic_notif_loop_sequence
        }
        val loopTitle = when (currentLoopMode) {
            "singleLoop" -> "单曲循环"
            "shuffle" -> "随机播放"
            else -> "顺序播放"
        }
        val playPauseIcon = if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
        val lyricsIcon = if (desktopLyricsEnabled) R.drawable.ic_notif_lyrics_on else R.drawable.ic_notif_lyrics_off
        val largeIcon = currentArtwork ?: fallbackAppIcon()

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        // 华为 / 荣耀（含 HarmonyOS / 卓易通 Android 16 兼容层）：
        // 保持 MediaSession 活跃驱动控制中心与锁屏的同时，在下拉通知栏渲染自定义 5 键卡片，
        // 避免系统吞掉 MediaStyle 卡片或截断 5 个交互按钮。
        if (useHuaweiCustomNotification) {
            val compactViews = buildHuaweiRemoteViews(
                layoutResId = R.layout.notif_media_huawei_compact,
                isExpanded = false,
                loopIcon = loopIcon,
                playPauseIcon = playPauseIcon,
                lyricsIcon = lyricsIcon,
                artwork = largeIcon
            )
            val expandedViews = buildHuaweiRemoteViews(
                layoutResId = R.layout.notif_media_huawei_expanded,
                isExpanded = true,
                loopIcon = loopIcon,
                playPauseIcon = playPauseIcon,
                lyricsIcon = lyricsIcon,
                artwork = largeIcon
            )
            return builder
                .setSmallIcon(R.drawable.ic_stat_xiangyue)
                .setColor(0xFF00C83C.toInt())
                .setContentTitle(currentTitle)
                .setContentText(currentArtist.ifBlank { "享乐播放中" })
                .setContentIntent(contentPendingIntent)
                .setCategory(Notification.CATEGORY_TRANSPORT)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setOnlyAlertOnce(true)
                .setOngoing(true)
                .setShowWhen(false)
                .setCustomContentView(compactViews)
                .setCustomBigContentView(expandedViews)
                .setStyle(Notification.DecoratedCustomViewStyle())
                .build()
        }

        val loopAction = Notification.Action.Builder(
            Icon.createWithResource(this, loopIcon),
            loopTitle,
            serviceActionPendingIntent(ACTION_CYCLE_LOOP, 104)
        ).build()

        val prevAction = Notification.Action.Builder(
            Icon.createWithResource(this, android.R.drawable.ic_media_previous),
            "上一首",
            serviceActionPendingIntent(ACTION_PREVIOUS, 101)
        ).build()

        val playPauseAction = Notification.Action.Builder(
            Icon.createWithResource(this, playPauseIcon),
            if (isPlaying) "暂停" else "播放",
            serviceActionPendingIntent(ACTION_TOGGLE, 102)
        ).build()

        val nextAction = Notification.Action.Builder(
            Icon.createWithResource(this, android.R.drawable.ic_media_next),
            "下一首",
            serviceActionPendingIntent(ACTION_NEXT, 103)
        ).build()

        val lyricsAction = Notification.Action.Builder(
            Icon.createWithResource(this, lyricsIcon),
            if (desktopLyricsEnabled) "关闭桌面歌词" else "开启桌面歌词",
            serviceActionPendingIntent(ACTION_TOGGLE_DESKTOP_LYRICS, 105)
        ).build()

        // 紧凑态展示 上一首(1)、播放/暂停(2)、下一首(3)；展开态完整展示 循环模式(0)、上一首(1)、播放/暂停(2)、下一首(3)、桌面歌词开关(4)
        val style = Notification.MediaStyle()
            .setMediaSession(mediaSession.sessionToken)
            .setShowActionsInCompactView(1, 2, 3)

        return builder
            .setSmallIcon(R.drawable.ic_stat_xiangyue)
            .setColor(0xFF00C83C.toInt())
            .setLargeIcon(largeIcon)
            .setContentTitle(currentTitle)
            .setContentText(currentArtist)
            .setContentIntent(contentPendingIntent)
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setShowWhen(false)
            .addAction(loopAction)
            .addAction(prevAction)
            .addAction(playPauseAction)
            .addAction(nextAction)
            .addAction(lyricsAction)
            .setStyle(style)
            .build()
    }

    private fun buildHuaweiRemoteViews(
        layoutResId: Int,
        isExpanded: Boolean,
        loopIcon: Int,
        playPauseIcon: Int,
        lyricsIcon: Int,
        artwork: Bitmap?
    ): RemoteViews {
        val rv = RemoteViews(packageName, layoutResId)
        rv.setTextViewText(R.id.notif_title, currentTitle.ifBlank { "享乐 · 享受音乐" })
        val subtitleText = currentArtist.ifBlank { if (isPlaying) "正在播放" else "已暂停" }
        rv.setTextViewText(R.id.notif_subtitle, subtitleText)
        if (artwork != null) {
            rv.setImageViewBitmap(R.id.notif_cover, artwork)
        } else {
            rv.setImageViewResource(R.id.notif_cover, R.mipmap.ic_launcher)
        }
        rv.setImageViewResource(R.id.notif_btn_play_pause, playPauseIcon)
        rv.setOnClickPendingIntent(R.id.notif_btn_prev, serviceActionPendingIntent(ACTION_PREVIOUS, 101))
        rv.setOnClickPendingIntent(R.id.notif_btn_play_pause, serviceActionPendingIntent(ACTION_TOGGLE, 102))
        rv.setOnClickPendingIntent(R.id.notif_btn_next, serviceActionPendingIntent(ACTION_NEXT, 103))

        if (isExpanded) {
            val lyricDisplay = currentLyricPrimary.ifBlank {
                if (isPlaying) "享乐高解析音频播放中" else "点击继续聆听"
            }
            rv.setTextViewText(R.id.notif_lyric, lyricDisplay)
            rv.setImageViewResource(R.id.notif_btn_loop, loopIcon)
            rv.setImageViewResource(R.id.notif_btn_lyrics, lyricsIcon)
            rv.setInt(
                R.id.notif_btn_lyrics,
                "setBackgroundResource",
                if (desktopLyricsEnabled) R.drawable.widget_chip_active_bg else R.drawable.widget_chip_bg
            )
            rv.setOnClickPendingIntent(R.id.notif_btn_loop, serviceActionPendingIntent(ACTION_CYCLE_LOOP, 104))
            rv.setOnClickPendingIntent(R.id.notif_btn_lyrics, serviceActionPendingIntent(ACTION_TOGGLE_DESKTOP_LYRICS, 105))
        }
        return rv
    }

    private fun serviceActionPendingIntent(actionName: String, reqCode: Int): PendingIntent {
        val intent = Intent(this, MediaPlaybackService::class.java).apply {
            action = actionName
        }
        return PendingIntent.getService(
            this,
            reqCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun clearAndStop() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Exception) {}
        notificationManager.cancel(NOTIFICATION_ID)
        stopSelf()
    }

    private fun fallbackAppIcon(): Bitmap? {
        return try {
            BitmapFactory.decodeResource(resources, R.mipmap.ic_launcher)
        } catch (_: Exception) {
            null
        }
    }

    private fun loadArtworkAsync(expectedKey: String, coverUri: String, audioUri: String) {
        artworkExecutor.execute {
            val bmp = decodeCoverBitmap(coverUri) ?: decodeEmbeddedAudioArtwork(audioUri)
            if (bmp != null) {
                mainHandler.post {
                    if (currentCoverKey == expectedKey) {
                        currentArtwork = bmp
                        updateSessionMetadata()
                        postMediaNotification()
                        syncDesktopWidgets(updateArtwork = true)
                    }
                }
            }
        }
    }

    private fun decodeCoverBitmap(rawUri: String): Bitmap? {
        val uriStr = rawUri.trim()
        if (uriStr.isEmpty()) return null
        return try {
            when {
                uriStr.startsWith("http://") || uriStr.startsWith("https://") -> {
                    val conn = (URL(uriStr).openConnection() as HttpURLConnection).apply {
                        connectTimeout = 6000
                        readTimeout = 6000
                        instanceFollowRedirects = true
                        setRequestProperty("User-Agent", "XiangYue-Music/1.0.0")
                    }
                    try {
                        if (conn.responseCode in 200..299) {
                            conn.inputStream.use { input ->
                                scaleBitmapDown(BitmapFactory.decodeStream(input))
                            }
                        } else {
                            null
                        }
                    } finally {
                        conn.disconnect()
                    }
                }
                uriStr.startsWith("content://") -> {
                    contentResolver.openInputStream(Uri.parse(uriStr))?.use { input ->
                        scaleBitmapDown(BitmapFactory.decodeStream(input))
                    }
                }
                uriStr.startsWith("file://") -> {
                    val path = Uri.parse(uriStr).path ?: return null
                    if (File(path).exists()) scaleBitmapDown(BitmapFactory.decodeFile(path)) else null
                }
                else -> {
                    if (File(uriStr).exists()) scaleBitmapDown(BitmapFactory.decodeFile(uriStr)) else null
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun decodeEmbeddedAudioArtwork(rawAudioUri: String): Bitmap? {
        val uriStr = rawAudioUri.trim()
        if (uriStr.isEmpty() || uriStr.startsWith("http://") || uriStr.startsWith("https://") || uriStr.startsWith("smb://")) {
            return null
        }
        val retriever = MediaMetadataRetriever()
        return try {
            if (uriStr.startsWith("content://")) {
                retriever.setDataSource(this, Uri.parse(uriStr))
            } else {
                val f = File(uriStr)
                if (!f.exists()) return null
                retriever.setDataSource(f.absolutePath)
            }
            val artBytes = retriever.embeddedPicture ?: return null
            scaleBitmapDown(BitmapFactory.decodeByteArray(artBytes, 0, artBytes.size))
        } catch (_: Exception) {
            null
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {}
        }
    }

    private fun scaleBitmapDown(src: Bitmap?, maxDim: Int = 512): Bitmap? {
        if (src == null) return null
        val w = src.width
        val h = src.height
        if (w <= maxDim && h <= maxDim) return src
        val ratio = maxDim.toFloat() / maxOf(w, h).toFloat()
        val dstW = (w * ratio).toInt().coerceAtLeast(1)
        val dstH = (h * ratio).toInt().coerceAtLeast(1)
        return Bitmap.createScaledBitmap(src, dstW, dstH, true)
    }
}
