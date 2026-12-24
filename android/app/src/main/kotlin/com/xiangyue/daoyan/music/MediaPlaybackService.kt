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
import android.media.MediaMetadata
import android.media.MediaMetadataRetriever
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * 《享乐》Android 原生系统通知栏媒体播放控制服务：
 * - 基于 MediaSession + Notification.MediaStyle，完整适配 Android 11+ / HyperOS 系统媒体中心卡片
 * - 支持显示圆角专辑封面、歌名、歌手、上一首 / 播放暂停 / 下一首控制键、可拖动播放进度条与起止时间
 * - 响应通知栏按钮、锁屏媒体卡片与蓝牙/线控媒体按键，并实时回调 Flutter 播放控制器
 */
class MediaPlaybackService : Service() {
    companion object {
        const val CHANNEL_ID = "xiangyue_media_playback_v2"
        const val NOTIFICATION_ID = 202609

        const val ACTION_UPDATE = "com.xiangyue.daoyan.music.action.UPDATE"
        const val ACTION_CLEAR = "com.xiangyue.daoyan.music.action.CLEAR"
        const val ACTION_PREVIOUS = "com.xiangyue.daoyan.music.action.PREVIOUS"
        const val ACTION_TOGGLE = "com.xiangyue.daoyan.music.action.TOGGLE"
        const val ACTION_NEXT = "com.xiangyue.daoyan.music.action.NEXT"

        const val EXTRA_SONG_ID = "songId"
        const val EXTRA_TITLE = "title"
        const val EXTRA_ARTIST = "artist"
        const val EXTRA_COVER_URI = "coverUri"
        const val EXTRA_AUDIO_URI = "audioUri"
        const val EXTRA_IS_PLAYING = "isPlaying"
        const val EXTRA_POSITION_MS = "positionMs"
        const val EXTRA_DURATION_MS = "durationMs"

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

    override fun onCreate() {
        super.onCreate()
        notificationManager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        ensureNotificationChannel()

        mediaSession = MediaSession(this, "XiangYueMediaSession").apply {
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
            })
            isActive = true
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_PREVIOUS -> {
                onMediaAction?.invoke("previous", null)
                return START_NOT_STICKY
            }
            ACTION_TOGGLE -> {
                onMediaAction?.invoke("toggle", null)
                return START_NOT_STICKY
            }
            ACTION_NEXT -> {
                onMediaAction?.invoke("next", null)
                return START_NOT_STICKY
            }
            ACTION_CLEAR -> {
                clearAndStop()
                return START_NOT_STICKY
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

                currentSongId = songId
                currentTitle = title
                currentArtist = artist
                isPlaying = playing
                currentPositionMs = posMs
                currentDurationMs = durMs

                val artKey = "$songId|$coverUri|$audioUri"
                if (artKey != currentCoverKey) {
                    currentCoverKey = artKey
                    currentArtwork = null
                    loadArtworkAsync(artKey, coverUri, audioUri)
                }

                updateSessionMetadata()
                updateSessionPlaybackState()
                postMediaNotification()
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        try {
            mediaSession.isActive = false
            mediaSession.release()
        } catch (_: Exception) {}
        artworkExecutor.shutdownNow()
        super.onDestroy()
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
        val builder = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, currentTitle)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, currentArtist)
            .putString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE, currentTitle)
            .putString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE, currentArtist)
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
        val state = PlaybackState.Builder()
            .setActions(actions)
            .setState(stateCode, currentPositionMs, speed)
            .build()
        mediaSession.setPlaybackState(state)
    }

    private fun postMediaNotification() {
        val notification = buildNotification()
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
        } catch (_: Throwable) {
            try {
                notificationManager.notify(NOTIFICATION_ID, notification)
            } catch (_: Throwable) {}
        }
    }

    private fun buildNotification(): Notification {
        val openAppIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPendingIntent = PendingIntent.getActivity(
            this,
            100,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val prevAction = Notification.Action.Builder(
            android.R.drawable.ic_media_previous,
            "上一首",
            serviceActionPendingIntent(ACTION_PREVIOUS, 101)
        ).build()

        val playPauseAction = Notification.Action.Builder(
            if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
            if (isPlaying) "暂停" else "播放",
            serviceActionPendingIntent(ACTION_TOGGLE, 102)
        ).build()

        val nextAction = Notification.Action.Builder(
            android.R.drawable.ic_media_next,
            "下一首",
            serviceActionPendingIntent(ACTION_NEXT, 103)
        ).build()

        val style = Notification.MediaStyle()
            .setMediaSession(mediaSession.sessionToken)
            .setShowActionsInCompactView(0, 1, 2)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val largeIcon = currentArtwork ?: fallbackAppIcon()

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
            .addAction(prevAction)
            .addAction(playPauseAction)
            .addAction(nextAction)
            .setStyle(style)
            .build()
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
