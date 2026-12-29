package com.xiangyue.daoyan.music

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.RectF
import android.widget.RemoteViews

/**
 * 《享乐 · XiangYue Music》Android 原生多尺寸桌面小部件统一更新器：
 * - 4×1 紧凑流体播控条（XiangYueCompactWidgetProvider）
 * - 4×2 流体歌词完整卡片（XiangYueMediumWidgetProvider）
 * - 2×2 精致方形唱片卡片（XiangYueSquareWidgetProvider）
 */
object XiangYueWidgetUpdater {
    private const val PREFS = "xiangyue_widget_state"
    private const val KEY_TITLE = "title"
    private const val KEY_ARTIST = "artist"
    private const val KEY_LYRIC = "lyric"
    private const val KEY_PLAYING = "isPlaying"
    private const val KEY_LOOP_MODE = "loopMode"
    private const val KEY_DESKTOP_LYRICS = "desktopLyricsEnabled"

    @Volatile
    private var cachedRoundedArtwork: Bitmap? = null

    fun saveAndUpdateAll(
        context: Context,
        title: String,
        artist: String,
        lyric: String,
        isPlaying: Boolean,
        loopMode: String,
        desktopLyricsEnabled: Boolean,
        artwork: Bitmap? = null,
        updateArtwork: Boolean = false
    ) {
        val appCtx = context.applicationContext
        appCtx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(KEY_TITLE, title.ifBlank { "享乐 · 享受音乐" })
            .putString(KEY_ARTIST, artist)
            .putString(KEY_LYRIC, lyric)
            .putBoolean(KEY_PLAYING, isPlaying)
            .putString(KEY_LOOP_MODE, loopMode)
            .putBoolean(KEY_DESKTOP_LYRICS, desktopLyricsEnabled)
            .apply()

        if (updateArtwork) {
            cachedRoundedArtwork = artwork?.let { makeRoundedBitmap(it, 160, 26f) }
        }

        refreshAllWidgets(appCtx)
    }

    fun refreshAllWidgets(context: Context) {
        val appCtx = context.applicationContext
        val manager = AppWidgetManager.getInstance(appCtx)
        val prefs = appCtx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val title = prefs.getString(KEY_TITLE, "享乐 · 享受音乐") ?: "享乐 · 享受音乐"
        val artist = prefs.getString(KEY_ARTIST, "点击开始聆听无损音乐") ?: ""
        val lyric = prefs.getString(KEY_LYRIC, "") ?: ""
        val isPlaying = prefs.getBoolean(KEY_PLAYING, false)
        val loopMode = prefs.getString(KEY_LOOP_MODE, "sequence") ?: "sequence"
        val desktopLyricsEnabled = prefs.getBoolean(KEY_DESKTOP_LYRICS, false)

        updateProvider(
            appCtx,
            manager,
            XiangYueCompactWidgetProvider::class.java,
            R.layout.widget_xiangyue_compact,
            title,
            artist,
            lyric,
            isPlaying,
            loopMode,
            desktopLyricsEnabled,
            isCompact = true,
            isMedium = false
        )
        updateProvider(
            appCtx,
            manager,
            XiangYueMediumWidgetProvider::class.java,
            R.layout.widget_xiangyue_medium,
            title,
            artist,
            lyric,
            isPlaying,
            loopMode,
            desktopLyricsEnabled,
            isCompact = false,
            isMedium = true
        )
        updateProvider(
            appCtx,
            manager,
            XiangYueSquareWidgetProvider::class.java,
            R.layout.widget_xiangyue_square,
            title,
            artist,
            lyric,
            isPlaying,
            loopMode,
            desktopLyricsEnabled,
            isCompact = false,
            isMedium = false
        )
    }

    private fun updateProvider(
        context: Context,
        manager: AppWidgetManager,
        providerClass: Class<*>,
        layoutId: Int,
        title: String,
        artist: String,
        lyric: String,
        isPlaying: Boolean,
        loopMode: String,
        desktopLyricsEnabled: Boolean,
        isCompact: Boolean,
        isMedium: Boolean
    ) {
        val ids = manager.getAppWidgetIds(ComponentName(context, providerClass))
        if (ids == null || ids.isEmpty()) return

        val views = RemoteViews(context.packageName, layoutId)
        views.setTextViewText(R.id.widget_title, title)

        val playIcon = if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
        views.setImageViewResource(R.id.widget_btn_play, playIcon)

        val art = cachedRoundedArtwork
        if (art != null) {
            views.setImageViewBitmap(R.id.widget_cover, art)
        } else {
            views.setImageViewResource(R.id.widget_cover, R.mipmap.ic_launcher)
        }

        val openAppPi = openAppPendingIntent(context)
        views.setOnClickPendingIntent(R.id.widget_root, openAppPi)
        views.setOnClickPendingIntent(R.id.widget_cover, openAppPi)

        views.setOnClickPendingIntent(
            R.id.widget_btn_prev,
            servicePendingIntent(context, MediaPlaybackService.ACTION_PREVIOUS, 301)
        )
        views.setOnClickPendingIntent(
            R.id.widget_btn_play,
            servicePendingIntent(context, MediaPlaybackService.ACTION_TOGGLE, 302)
        )
        views.setOnClickPendingIntent(
            R.id.widget_btn_next,
            servicePendingIntent(context, MediaPlaybackService.ACTION_NEXT, 303)
        )

        if (isCompact) {
            val sub = if (lyric.isNotBlank()) "♪ $lyric" else artist.ifBlank { "点击打开播放器" }
            views.setTextViewText(R.id.widget_subtitle, sub)
            views.setImageViewResource(
                R.id.widget_btn_lyrics,
                if (desktopLyricsEnabled) R.drawable.ic_notif_lyrics_on else R.drawable.ic_notif_lyrics_off
            )
            views.setInt(
                R.id.widget_btn_lyrics,
                "setBackgroundResource",
                if (desktopLyricsEnabled) R.drawable.widget_chip_active_bg else R.drawable.widget_chip_bg
            )
            views.setOnClickPendingIntent(
                R.id.widget_btn_lyrics,
                servicePendingIntent(context, MediaPlaybackService.ACTION_TOGGLE_DESKTOP_LYRICS, 304)
            )
        } else if (isMedium) {
            views.setTextViewText(R.id.widget_subtitle, artist.ifBlank { "纯净无损直出 · 点击打开播放器" })
            views.setTextViewText(
                R.id.widget_lyric_line,
                if (lyric.isNotBlank()) "♪ $lyric" else "♪ 享乐 · 享受音乐"
            )
            views.setTextViewText(R.id.widget_loop_label, loopModeLabel(loopMode))
            views.setImageViewResource(R.id.widget_btn_loop, loopModeIcon(loopMode))
            views.setImageViewResource(
                R.id.widget_btn_lyrics,
                if (desktopLyricsEnabled) R.drawable.ic_notif_lyrics_on else R.drawable.ic_notif_lyrics_off
            )
            views.setInt(
                R.id.widget_btn_lyrics,
                "setBackgroundResource",
                if (desktopLyricsEnabled) R.drawable.widget_chip_active_bg else R.drawable.widget_chip_bg
            )
            views.setOnClickPendingIntent(
                R.id.widget_btn_loop,
                servicePendingIntent(context, MediaPlaybackService.ACTION_CYCLE_LOOP, 305)
            )
            views.setOnClickPendingIntent(
                R.id.widget_btn_lyrics,
                servicePendingIntent(context, MediaPlaybackService.ACTION_TOGGLE_DESKTOP_LYRICS, 304)
            )
        } else {
            val squareText = when {
                lyric.isNotBlank() -> lyric
                artist.isNotBlank() -> artist
                else -> "点击开始聆听无损音乐"
            }
            views.setTextViewText(R.id.widget_lyric_line, squareText)
        }

        for (id in ids) {
            try {
                manager.updateAppWidget(id, views)
            } catch (_: Throwable) {}
        }
    }

    private fun loopModeIcon(mode: String): Int = when (mode) {
        "singleLoop" -> R.drawable.ic_notif_loop_single
        "shuffle" -> R.drawable.ic_notif_loop_shuffle
        else -> R.drawable.ic_notif_loop_sequence
    }

    private fun loopModeLabel(mode: String): String = when (mode) {
        "singleLoop" -> "单曲循环"
        "shuffle" -> "随机播放"
        else -> "顺序播放"
    }

    private fun openAppPendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            context,
            300,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun servicePendingIntent(context: Context, actionName: String, reqCode: Int): PendingIntent {
        val intent = Intent(context, MediaPlaybackService::class.java).apply {
            action = actionName
        }
        return PendingIntent.getService(
            context,
            reqCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun makeRoundedBitmap(src: Bitmap, sizePx: Int, radiusPx: Float): Bitmap? {
        return try {
            val scaled = Bitmap.createScaledBitmap(src, sizePx, sizePx, true)
            val output = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(output)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            val rect = Rect(0, 0, sizePx, sizePx)
            val rectF = RectF(rect)
            canvas.drawRoundRect(rectF, radiusPx, radiusPx, paint)
            paint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
            canvas.drawBitmap(scaled, rect, rect, paint)
            output
        } catch (_: Throwable) {
            null
        }
    }
}

class XiangYueCompactWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        XiangYueWidgetUpdater.refreshAllWidgets(context)
    }
}

class XiangYueMediumWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        XiangYueWidgetUpdater.refreshAllWidgets(context)
    }
}

class XiangYueSquareWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        XiangYueWidgetUpdater.refreshAllWidgets(context)
    }
}
