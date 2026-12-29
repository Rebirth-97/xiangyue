package com.xiangyue.daoyan.music

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * 《享乐》Android 原生桌面悬浮歌词管理器：
 * - 支持两种显示样式：
 *   1. player（App 播放界面居中多行滚动样式，可自定义 1~5 行）
 *   2. mv_dual（经典电视 MV 双行对角样式：左上角当前高亮，右下角下一句）
 * - 支持在悬浮窗内直接展开「样式面板」实时调节：
 *   显示模式、行数、字号、宽度、高度、高亮色、非高亮色、背景色、背景不透明度
 * - 所有调整均即时生效并双向同步回 Flutter 持久化存储
 * - 支持单击歌词区直达 App 播放界面，双击歌词区直达 App 歌词适配设置界面
 */
object DesktopLyricsOverlayManager {
    private const val PREF_NAME = "xiangyue_desktop_lyrics_prefs"
    private const val KEY_POS_Y = "overlay_pos_y"

    private val HIGHLIGHT_PALETTE = intArrayOf(
        0xFF3BF58A.toInt(),
        0xFF38BDF8.toInt(),
        0xFFFFD166.toInt(),
        0xFFFF6B95.toInt(),
        0xFFC084FC.toInt(),
        0xFFFFFFFF.toInt(),
        0xFFFF7A45.toInt()
    )

    private val NORMAL_PALETTE = intArrayOf(
        0xFFE8F4FF.toInt(),
        0xFFB0C4DE.toInt(),
        0xFFA7F3D0.toInt(),
        0xFFFDE68A.toInt(),
        0xFFFBCFE8.toInt(),
        0xFF94A3B8.toInt()
    )

    private val BG_PALETTE = intArrayOf(
        0xFF102036.toInt(),
        0xFF0A0E14.toInt(),
        0xFF0D261F.toInt(),
        0xFF1E1330.toInt(),
        0xFF241914.toInt(),
        0xFFF4F8FC.toInt()
    )

    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    var onOverlayAction: ((action: String, value: Any?) -> Unit)? = null

    private var windowManager: WindowManager? = null
    private var rootView: LinearLayout? = null
    private var toolbarView: LinearLayout? = null
    private var stylePanelView: LinearLayout? = null
    private var lyricContainerView: LinearLayout? = null
    private var layoutParams: WindowManager.LayoutParams? = null

    private var isShown: Boolean = false
    private var isLocked: Boolean = false
    private var isStylePanelExpanded: Boolean = false
    private var isDualLine: Boolean = true
    private var fontSizeSp: Float = 18f
    private var style: String = "mv_dual"
    private var lineCount: Int = 2
    private var widthPercent: Float = 0.92f
    private var heightDp: Float = 0f
    private var lyricHighlightColor: Int = 0xFF3BF58A.toInt()
    private var lyricNormalColor: Int = 0xFFE8F4FF.toInt()
    private var overlayBgColor: Int = 0xFF102036.toInt()
    private var bgOpacity: Float = 0.78f

    private var lastPrimary: String = ""
    private var lastSecondary: String = ""
    private var lastLines: List<String> = emptyList()
    private var lastActiveIndex: Int = 0
    private var lastTitle: String = "享乐"
    private var lastArtist: String = ""

    private var pendingSingleTap: Runnable? = null
    private var lastTapUpTime: Long = 0L

    fun hasOverlayPermission(context: Context): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            Settings.canDrawOverlays(context)
        } else {
            true
        }
    }

    fun requestOverlayPermission(activity: Activity): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return try {
            val intent = Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                Uri.parse("package:${activity.packageName}")
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun ensureOpaqueColor(color: Int): Int {
        return if ((color ushr 24) == 0) (color or 0xFF000000.toInt()) else color
    }

    fun configure(
        context: Context,
        enabled: Boolean,
        locked: Boolean,
        fontSizeSp: Float,
        dualLine: Boolean,
        style: String = this.style,
        lineCount: Int = this.lineCount,
        widthPercent: Float = this.widthPercent,
        heightDp: Float = this.heightDp,
        highlightColor: Int = this.lyricHighlightColor,
        normalColor: Int = this.lyricNormalColor,
        bgColor: Int = this.overlayBgColor,
        bgOpacity: Float = this.bgOpacity
    ): Boolean {
        this.isLocked = locked
        if (locked) {
            this.isStylePanelExpanded = false
        }
        this.fontSizeSp = fontSizeSp.coerceIn(13f, 28f)
        this.isDualLine = dualLine
        this.style = if (style == "player") "player" else "mv_dual"
        this.lineCount = lineCount.coerceIn(1, 5)
        this.widthPercent = widthPercent.coerceIn(0.55f, 1.0f)
        this.heightDp = if (heightDp <= 0f) 0f else heightDp.coerceIn(72f, 280f)
        this.lyricHighlightColor = ensureOpaqueColor(highlightColor)
        this.lyricNormalColor = ensureOpaqueColor(normalColor)
        this.overlayBgColor = ensureOpaqueColor(bgColor)
        this.bgOpacity = bgOpacity.coerceIn(0.0f, 1.0f)

        if (!enabled) {
            mainHandler.post { hideInternal() }
            return true
        }
        if (!hasOverlayPermission(context)) {
            mainHandler.post { hideInternal() }
            return false
        }
        mainHandler.post {
            ensureOverlayCreated(context.applicationContext)
            applyStyleInternal(context.applicationContext)
            renderStylePanelInternal(context.applicationContext)
            renderLyricInternal(context.applicationContext)
        }
        return true
    }

    fun updateLyric(
        context: Context,
        primary: String,
        secondary: String,
        lines: List<String>? = null,
        activeIndex: Int? = null,
        title: String,
        artist: String,
        isPlaying: Boolean
    ) {
        lastPrimary = primary.trim()
        lastSecondary = secondary.trim()
        if (lines != null) {
            lastLines = lines
        }
        if (activeIndex != null) {
            lastActiveIndex = activeIndex
        }
        if (title.isNotBlank()) lastTitle = title.trim()
        lastArtist = artist.trim()
        if (!isShown) return
        mainHandler.post {
            renderLyricInternal(context.applicationContext)
        }
    }

    private fun emitConfigPatch() {
        val patch = mapOf<String, Any>(
            "style" to style,
            "lineCount" to lineCount,
            "fontSize" to fontSizeSp.toDouble(),
            "widthPercent" to widthPercent.toDouble(),
            "heightDp" to heightDp.toDouble(),
            "highlightColor" to (lyricHighlightColor.toLong() and 0xFFFFFFFFL),
            "normalColor" to (lyricNormalColor.toLong() and 0xFFFFFFFFL),
            "bgColor" to (overlayBgColor.toLong() and 0xFFFFFFFFL),
            "bgOpacity" to bgOpacity.toDouble(),
            "locked" to isLocked
        )
        onOverlayAction?.invoke("config_patch", patch)
    }

    private fun bringAppToFront(appContext: Context) {
        try {
            val intent = Intent(appContext, MainActivity::class.java).apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
                )
            }
            appContext.startActivity(intent)
        } catch (_: Exception) {}
    }

    private fun ensureOverlayCreated(appContext: Context) {
        if (isShown && rootView != null) return
        val wm = appContext.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        windowManager = wm

        val density = appContext.resources.displayMetrics.density
        fun dp(v: Int): Int = (v * density).roundToInt()

        val container = LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(12), dp(8), dp(12), dp(10))
        }

        val toolbar = LinearLayout(appContext).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(2), 0, dp(2), dp(5))
        }

        val brandTag = TextView(appContext).apply {
            text = "享乐歌词"
            setTextColor(Color.parseColor("#B8D6EC"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            typeface = Typeface.DEFAULT_BOLD
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }
        toolbar.addView(brandTag)

        fun makeActionChip(label: String, accent: Boolean = false, onClick: () -> Unit): TextView {
            return TextView(appContext).apply {
                text = label
                setTextColor(if (accent) Color.parseColor("#3BF58A") else Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
                typeface = Typeface.DEFAULT_BOLD
                setPadding(dp(7), dp(3), dp(7), dp(3))
                background = GradientDrawable().apply {
                    cornerRadius = dp(10).toFloat()
                    setColor(if (accent) Color.parseColor("#2900C83C") else Color.parseColor("#26FFFFFF"))
                }
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply {
                    marginStart = dp(5)
                }
                setOnClickListener { onClick() }
            }
        }

        toolbar.addView(makeActionChip("样式", accent = true) {
            isStylePanelExpanded = !isStylePanelExpanded
            applyStyleInternal(appContext)
            renderStylePanelInternal(appContext)
        })
        toolbar.addView(makeActionChip("全屏") {
            isStylePanelExpanded = false
            applyStyleInternal(appContext)
            renderStylePanelInternal(appContext)
            bringAppToFront(appContext)
            onOverlayAction?.invoke("open_fullscreen_lyrics", true)
        })
        toolbar.addView(makeActionChip("A-") {
            fontSizeSp = (fontSizeSp - 1.5f).coerceIn(13f, 28f)
            applyStyleInternal(appContext)
            renderStylePanelInternal(appContext)
            renderLyricInternal(appContext)
            emitConfigPatch()
        })
        toolbar.addView(makeActionChip("A+") {
            fontSizeSp = (fontSizeSp + 1.5f).coerceIn(13f, 28f)
            applyStyleInternal(appContext)
            renderStylePanelInternal(appContext)
            renderLyricInternal(appContext)
            emitConfigPatch()
        })
        toolbar.addView(makeActionChip("锁定") {
            isLocked = true
            isStylePanelExpanded = false
            applyStyleInternal(appContext)
            renderStylePanelInternal(appContext)
            onOverlayAction?.invoke("lock", true)
        })
        toolbar.addView(makeActionChip("✕") {
            hideInternal()
            onOverlayAction?.invoke("close", true)
        })

        val lyricContainer = LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_VERTICAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            )
        }

        val stylePanel = LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            visibility = View.GONE
            setPadding(dp(6), dp(8), dp(6), dp(4))
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(6)
            }
        }

        container.addView(
            toolbar,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            )
        )
        container.addView(lyricContainer)
        container.addView(stylePanel)

        val windowType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        val prefs = appContext.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        val savedY = prefs.getInt(KEY_POS_Y, dp(110))
        val screenWidth = appContext.resources.displayMetrics.widthPixels

        val params = WindowManager.LayoutParams(
            (screenWidth * widthPercent).roundToInt(),
            computeWindowHeight(density),
            windowType,
            computeFlags(isLocked),
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            x = 0
            y = savedY
        }

        val touchSlop = ViewConfiguration.get(appContext).scaledTouchSlop
        var initialY = 0
        var initialTouchX = 0f
        var initialTouchY = 0f
        var isDragging = false

        val dragAndTapListener = View.OnTouchListener { _, event ->
            if (isLocked) return@OnTouchListener false
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    initialY = params.y
                    initialTouchX = event.rawX
                    initialTouchY = event.rawY
                    isDragging = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - initialTouchX
                    val dy = event.rawY - initialTouchY
                    if (!isDragging && (abs(dx) > touchSlop || abs(dy) > touchSlop)) {
                        isDragging = true
                        pendingSingleTap?.let { mainHandler.removeCallbacks(it) }
                        pendingSingleTap = null
                    }
                    if (isDragging) {
                        val maxH = appContext.resources.displayMetrics.heightPixels - dp(90)
                        params.y = (initialY + dy.roundToInt()).coerceIn(dp(24), maxH.coerceAtLeast(dp(100)))
                        try {
                            wm.updateViewLayout(container, params)
                        } catch (_: Exception) {}
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    if (isDragging) {
                        prefs.edit().putInt(KEY_POS_Y, params.y).apply()
                    } else if (!isStylePanelExpanded) {
                        val now = System.currentTimeMillis()
                        if (now - lastTapUpTime <= 280L) {
                            pendingSingleTap?.let { mainHandler.removeCallbacks(it) }
                            pendingSingleTap = null
                            lastTapUpTime = 0L
                            bringAppToFront(appContext)
                            onOverlayAction?.invoke("open_lyrics_settings", true)
                        } else {
                            lastTapUpTime = now
                            val task = Runnable {
                                pendingSingleTap = null
                                bringAppToFront(appContext)
                                onOverlayAction?.invoke("open_player", true)
                            }
                            pendingSingleTap = task
                            mainHandler.postDelayed(task, 290L)
                        }
                    }
                    true
                }
                else -> false
            }
        }
        container.setOnTouchListener(dragAndTapListener)

        try {
            wm.addView(container, params)
            rootView = container
            toolbarView = toolbar
            stylePanelView = stylePanel
            lyricContainerView = lyricContainer
            layoutParams = params
            isShown = true
        } catch (_: Exception) {
            hideInternal()
        }
    }

    private fun computeWindowHeight(density: Float): Int {
        if (isStylePanelExpanded) return WindowManager.LayoutParams.WRAP_CONTENT
        return if (heightDp >= 64f) {
            (heightDp * density).roundToInt()
        } else {
            WindowManager.LayoutParams.WRAP_CONTENT
        }
    }

    private fun computeFlags(locked: Boolean): Int {
        var flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
        if (locked) {
            flags = flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
        }
        return flags
    }

    private fun applyStyleInternal(appContext: Context) {
        val container = rootView ?: return
        val params = layoutParams ?: return
        val wm = windowManager ?: return
        val density = appContext.resources.displayMetrics.density
        val screenWidth = appContext.resources.displayMetrics.widthPixels

        toolbarView?.visibility = if (isLocked) View.GONE else View.VISIBLE
        stylePanelView?.visibility =
            if (!isLocked && isStylePanelExpanded) View.VISIBLE else View.GONE

        val effectiveAlpha = if (isLocked) {
            (bgOpacity * 255f).roundToInt().coerceIn(0, 255)
        } else {
            // 未锁定时保留最低可见底色方便拖动；若用户调为 0% 则仍保留极淡边框
            (bgOpacity * 255f).roundToInt().coerceIn(0, 255)
        }
        val bgArgb = Color.argb(
            effectiveAlpha,
            Color.red(overlayBgColor),
            Color.green(overlayBgColor),
            Color.blue(overlayBgColor)
        )
        val borderAlpha = if (isLocked) {
            if (effectiveAlpha > 15) 60 else 0
        } else {
            110
        }
        val borderArgb = Color.argb(
            borderAlpha,
            Color.red(lyricHighlightColor),
            Color.green(lyricHighlightColor),
            Color.blue(lyricHighlightColor)
        )

        if (effectiveAlpha == 0 && borderAlpha == 0) {
            container.background = null
        } else {
            container.background = GradientDrawable().apply {
                cornerRadius = 18f * density
                setColor(bgArgb)
                if (borderAlpha > 0) {
                    setStroke((1.2f * density).roundToInt(), borderArgb)
                }
            }
        }

        // 歌词区在固定高度模式下垂直居中填满
        val lp = lyricContainerView?.layoutParams as? LinearLayout.LayoutParams
        if (lp != null) {
            lp.height = if (!isStylePanelExpanded && heightDp >= 64f) 0 else LinearLayout.LayoutParams.WRAP_CONTENT
            lp.weight = if (!isStylePanelExpanded && heightDp >= 64f) 1f else 0f
            lyricContainerView?.layoutParams = lp
        }

        params.width = (screenWidth * widthPercent).roundToInt()
        params.height = computeWindowHeight(density)
        params.flags = computeFlags(isLocked)
        try {
            wm.updateViewLayout(container, params)
        } catch (_: Exception) {}
    }

    private fun renderStylePanelInternal(appContext: Context) {
        val panel = stylePanelView ?: return
        panel.removeAllViews()
        if (isLocked || !isStylePanelExpanded) {
            panel.visibility = View.GONE
            return
        }
        panel.visibility = View.VISIBLE

        val density = appContext.resources.displayMetrics.density
        fun dp(v: Int): Int = (v * density).roundToInt()

        panel.background = GradientDrawable().apply {
            cornerRadius = 14f * density
            setColor(Color.parseColor("#CC0A1626"))
            setStroke(dp(1), Color.parseColor("#33FFFFFF"))
        }

        fun makeRow(label: String): Pair<LinearLayout, LinearLayout> {
            val row = LinearLayout(appContext).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply {
                    bottomMargin = dp(6)
                }
            }
            val titleTv = TextView(appContext).apply {
                text = label
                setTextColor(Color.parseColor("#A8C5DE"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
                typeface = Typeface.DEFAULT_BOLD
                layoutParams = LinearLayout.LayoutParams(dp(46), LinearLayout.LayoutParams.WRAP_CONTENT)
            }
            val scroll = HorizontalScrollView(appContext).apply {
                isHorizontalScrollBarEnabled = false
                layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
            }
            val items = LinearLayout(appContext).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            scroll.addView(items)
            row.addView(titleTv)
            row.addView(scroll)
            return row to items
        }

        fun makeChip(label: String, active: Boolean, onClick: () -> Unit): TextView {
            return TextView(appContext).apply {
                text = label
                setTextColor(if (active) Color.parseColor("#071420") else Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
                typeface = if (active) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
                setPadding(dp(8), dp(3), dp(8), dp(3))
                background = GradientDrawable().apply {
                    cornerRadius = dp(9).toFloat()
                    setColor(if (active) lyricHighlightColor else Color.parseColor("#24FFFFFF"))
                }
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply {
                    marginEnd = dp(5)
                }
                setOnClickListener { onClick() }
            }
        }

        fun makeSwatch(argb: Int, selected: Boolean, onClick: () -> Unit): View {
            return View(appContext).apply {
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(argb)
                    setStroke(
                        dp(if (selected) 2 else 1),
                        if (selected) Color.WHITE else Color.parseColor("#66FFFFFF")
                    )
                }
                layoutParams = LinearLayout.LayoutParams(dp(22), dp(22)).apply {
                    marginEnd = dp(7)
                }
                setOnClickListener { onClick() }
            }
        }

        fun applyAndSync() {
            applyStyleInternal(appContext)
            renderStylePanelInternal(appContext)
            renderLyricInternal(appContext)
            emitConfigPatch()
        }

        // 1. 模式 & 行数
        val (modeRow, modeItems) = makeRow("模式")
        modeItems.addView(makeChip("MV双行", style == "mv_dual") {
            style = "mv_dual"
            applyAndSync()
        })
        modeItems.addView(makeChip("播放页", style == "player") {
            style = "player"
            applyAndSync()
        })
        for (n in 1..5) {
            modeItems.addView(makeChip("${n}行", style == "player" && lineCount == n) {
                style = "player"
                lineCount = n
                applyAndSync()
            })
        }
        panel.addView(modeRow)

        // 2. 尺寸（字号 / 宽 / 高 / 不透明度）
        val (sizeRow, sizeItems) = makeRow("尺寸")
        sizeItems.addView(makeChip("字${fontSizeSp.roundToInt()}", false) {
            fontSizeSp = if (fontSizeSp >= 26f) 14f else fontSizeSp + 2f
            applyAndSync()
        })
        sizeItems.addView(makeChip("宽-", false) {
            widthPercent = (widthPercent - 0.05f).coerceIn(0.55f, 1.0f)
            applyAndSync()
        })
        sizeItems.addView(makeChip("宽${(widthPercent * 100).roundToInt()}%", true) {
            widthPercent = 0.92f
            applyAndSync()
        })
        sizeItems.addView(makeChip("宽+", false) {
            widthPercent = (widthPercent + 0.05f).coerceIn(0.55f, 1.0f)
            applyAndSync()
        })
        sizeItems.addView(makeChip(if (heightDp < 64f) "高:自动" else "高:${heightDp.roundToInt()}", false) {
            heightDp = when {
                heightDp < 64f -> 110f
                heightDp >= 230f -> 0f
                else -> heightDp + 30f
            }
            applyAndSync()
        })
        panel.addView(sizeRow)

        // 3. 高亮颜色
        val (hlRow, hlItems) = makeRow("高亮色")
        for (c in HIGHLIGHT_PALETTE) {
            hlItems.addView(makeSwatch(c, lyricHighlightColor == c) {
                lyricHighlightColor = c
                applyAndSync()
            })
        }
        if (HIGHLIGHT_PALETTE.none { it == lyricHighlightColor }) {
            hlItems.addView(makeSwatch(lyricHighlightColor, true) {})
        }
        hlItems.addView(makeChip("色盘", false) {
            isStylePanelExpanded = false
            applyStyleInternal(appContext)
            renderStylePanelInternal(appContext)
            bringAppToFront(appContext)
            onOverlayAction?.invoke("open_lyrics_settings", true)
        })
        panel.addView(hlRow)

        // 4. 非高亮颜色
        val (nmRow, nmItems) = makeRow("普词色")
        for (c in NORMAL_PALETTE) {
            nmItems.addView(makeSwatch(c, lyricNormalColor == c) {
                lyricNormalColor = c
                applyAndSync()
            })
        }
        if (NORMAL_PALETTE.none { it == lyricNormalColor }) {
            nmItems.addView(makeSwatch(lyricNormalColor, true) {})
        }
        nmItems.addView(makeChip("色盘", false) {
            isStylePanelExpanded = false
            applyStyleInternal(appContext)
            renderStylePanelInternal(appContext)
            bringAppToFront(appContext)
            onOverlayAction?.invoke("open_lyrics_settings", true)
        })
        panel.addView(nmRow)

        // 5. 背景色 & 不透明度
        val (bgRow, bgItems) = makeRow("背景")
        for (c in BG_PALETTE) {
            bgItems.addView(makeSwatch(c, overlayBgColor == c) {
                overlayBgColor = c
                applyAndSync()
            })
        }
        if (BG_PALETTE.none { it == overlayBgColor }) {
            bgItems.addView(makeSwatch(overlayBgColor, true) {})
        }
        bgItems.addView(makeChip("色盘", false) {
            isStylePanelExpanded = false
            applyStyleInternal(appContext)
            renderStylePanelInternal(appContext)
            bringAppToFront(appContext)
            onOverlayAction?.invoke("open_lyrics_settings", true)
        })
        bgItems.addView(makeChip("透-", false) {
            bgOpacity = (bgOpacity - 0.12f).coerceIn(0.0f, 1.0f)
            applyAndSync()
        })
        bgItems.addView(makeChip("${(bgOpacity * 100).roundToInt()}%", true) {
            bgOpacity = if (bgOpacity > 0.05f) 0.0f else 0.78f
            applyAndSync()
        })
        bgItems.addView(makeChip("透+", false) {
            bgOpacity = (bgOpacity + 0.12f).coerceIn(0.0f, 1.0f)
            applyAndSync()
        })
        panel.addView(bgRow)
    }

    private fun renderLyricInternal(appContext: Context) {
        val container = lyricContainerView ?: return
        val density = appContext.resources.displayMetrics.density
        fun dp(v: Int): Int = (v * density).roundToInt()

        container.removeAllViews()

        val fallbackMain = when {
            lastPrimary.isNotBlank() -> lastPrimary
            lastTitle.isNotBlank() && lastArtist.isNotBlank() -> "$lastTitle - $lastArtist"
            lastTitle.isNotBlank() -> lastTitle
            else -> "享乐 · 享受音乐"
        }

        if (style == "mv_dual") {
            val activeTextColor = lyricHighlightColor
            val secondaryTextColor = lyricNormalColor
            val topTv = TextView(appContext).apply {
                text = fallbackMain
                gravity = Gravity.START
                setTextColor(activeTextColor)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, fontSizeSp)
                typeface = Typeface.DEFAULT_BOLD
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                setShadowLayer(6f, 0f, 2f, Color.parseColor("#D8000000"))
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply {
                    marginEnd = dp(18)
                }
            }
            container.addView(topTv)

            val bottomText = when {
                lastSecondary.isNotBlank() -> lastSecondary
                lastArtist.isNotBlank() && lastPrimary.isNotBlank() -> "$lastTitle · $lastArtist"
                else -> ""
            }
            if (bottomText.isNotBlank()) {
                val bottomTv = TextView(appContext).apply {
                    text = bottomText
                    gravity = Gravity.END
                    setTextColor(secondaryTextColor)
                    setTextSize(
                        TypedValue.COMPLEX_UNIT_SP,
                        (fontSizeSp * 0.82f).coerceAtLeast(11.5f)
                    )
                    maxLines = 1
                    ellipsize = TextUtils.TruncateAt.END
                    setShadowLayer(5f, 0f, 1.5f, Color.parseColor("#CC000000"))
                    layoutParams = LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT,
                        LinearLayout.LayoutParams.WRAP_CONTENT
                    ).apply {
                        topMargin = dp(4)
                        marginStart = dp(18)
                    }
                }
                container.addView(bottomTv)
            }
            return
        }

        val displayLines = if (lastLines.isNotEmpty()) {
            lastLines.take(lineCount)
        } else {
            buildList {
                add(fallbackMain)
                if (lineCount >= 2 && isDualLine && lastSecondary.isNotBlank()) {
                    add(lastSecondary)
                }
            }
        }
        val activeIdx = if (lastLines.isNotEmpty()) {
            lastActiveIndex.coerceIn(0, (displayLines.size - 1).coerceAtLeast(0))
        } else {
            0
        }

        displayLines.forEachIndexed { idx, textLine ->
            val isActive = idx == activeIdx
            val lineColor = if (isActive) lyricHighlightColor else lyricNormalColor
            val tv = TextView(appContext).apply {
                text = textLine
                gravity = Gravity.CENTER
                setTextColor(lineColor)
                alpha = if (isActive) 1.0f else 0.78f
                setTextSize(
                    TypedValue.COMPLEX_UNIT_SP,
                    if (isActive) fontSizeSp else (fontSizeSp * 0.78f).coerceAtLeast(11f)
                )
                typeface = if (isActive) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
                maxLines = if (lineCount == 1) 2 else 1
                ellipsize = TextUtils.TruncateAt.END
                setShadowLayer(
                    if (isActive) 6f else 4f,
                    0f,
                    if (isActive) 2f else 1.2f,
                    Color.parseColor("#D0000000")
                )
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply {
                    if (idx > 0) topMargin = dp(3)
                }
            }
            container.addView(tv)
        }
    }

    private fun hideInternal() {
        pendingSingleTap?.let { mainHandler.removeCallbacks(it) }
        pendingSingleTap = null
        isStylePanelExpanded = false
        val container = rootView
        if (container != null) {
            try {
                windowManager?.removeView(container)
            } catch (_: Exception) {}
        }
        rootView = null
        toolbarView = null
        stylePanelView = null
        lyricContainerView = null
        layoutParams = null
        isShown = false
    }
}
