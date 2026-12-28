package com.xiangyue.daoyan.music

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import org.json.JSONObject

/**
 * 原生 WebView 第三方音乐平台登录窗口（支持手机号验证码、微信/QQ/App 扫码登录，自动捕获并回传登录态 Cookie）。
 * 仅在本地提取会话凭证，不记录明文密码。
 */
class PlatformLoginActivity : Activity() {
    companion object {
        const val EXTRA_PLATFORM_ID = "platformId"
        const val EXTRA_PLATFORM_NAME = "platformName"
        const val EXTRA_LOGIN_URL = "loginUrl"
        const val EXTRA_COOKIE_DOMAINS = "cookieDomains"
        const val EXTRA_USE_DESKTOP_UA = "useDesktopUa"

        const val RESULT_COOKIE = "cookie"
        const val RESULT_EXTRA_JSON = "extraJson"
        const val RESULT_FINAL_URL = "finalUrl"
    }

    private lateinit var webView: WebView
    private lateinit var progressBar: ProgressBar
    private val handler = Handler(Looper.getMainLooper())
    private var platformId: String = ""
    private var cookieDomains: List<String> = emptyList()
    private var useDesktopUa: Boolean = false
    private var finishedWithResult = false
    private var pollActive = false

    private val pollRunnable = object : Runnable {
        override fun run() {
            if (!pollActive || finishedWithResult || isFinishing) return
            val merged = collectMergedCookies()
            if (isAuthCookieReady(platformId, merged)) {
                finishWithExtractedSession(merged)
                return
            }
            handler.postDelayed(this, 1200L)
        }
    }

    private fun dp(v: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), resources.displayMetrics).toInt()

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        platformId = intent.getStringExtra(EXTRA_PLATFORM_ID) ?: ""
        val platformName = intent.getStringExtra(EXTRA_PLATFORM_NAME) ?: "音乐平台"
        val loginUrl = intent.getStringExtra(EXTRA_LOGIN_URL) ?: ("https://" + "music.163.com/")
        cookieDomains = intent.getStringArrayListExtra(EXTRA_COOKIE_DOMAINS) ?: emptyList()
        useDesktopUa = intent.getBooleanExtra(EXTRA_USE_DESKTOP_UA, false)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.WHITE)
            fitsSystemWindows = true
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        }

        val toolbar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.parseColor("#F8FBFE"))
            setPadding(dp(12), dp(10), dp(12), dp(10))
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
        }

        val closeBtn = TextView(this).apply {
            text = "✕"
            textSize = 18f
            setTextColor(Color.parseColor("#162A40"))
            gravity = Gravity.CENTER
            setPadding(dp(8), dp(4), dp(12), dp(4))
            setOnClickListener {
                setResult(RESULT_CANCELED)
                finish()
            }
        }

        val titleView = TextView(this).apply {
            text = "登录 $platformName"
            textSize = 16f
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(Color.parseColor("#162A40"))
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }

        val confirmBtn = Button(this).apply {
            text = "提取凭证"
            textSize = 12.5f
            isAllCaps = false
            setTextColor(Color.WHITE)
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#00C83C"))
                cornerRadius = dp(18).toFloat()
            }
            setPadding(dp(14), dp(6), dp(14), dp(6))
            minHeight = dp(34)
            minimumHeight = dp(34)
            setOnClickListener {
                finishWithExtractedSession(collectMergedCookies())
            }
        }

        val uaToggleBtn = TextView(this).apply {
            text = if (useDesktopUa) "切移动版" else "切桌面版"
            textSize = 11.5f
            setTextColor(Color.parseColor("#3B556E"))
            setPadding(dp(8), dp(6), dp(10), dp(6))
            setOnClickListener {
                useDesktopUa = !useDesktopUa
                text = if (useDesktopUa) "切移动版" else "切桌面版"
                webView.settings.userAgentString = if (useDesktopUa) {
                    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
                } else {
                    "Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"
                }
                webView.reload()
            }
        }

        toolbar.addView(closeBtn)
        toolbar.addView(titleView)
        toolbar.addView(uaToggleBtn)
        toolbar.addView(confirmBtn)
        root.addView(toolbar)

        val tipBar = TextView(this).apply {
            text = "已启用移动端模式，支持直接唤起本机 App 授权、手机号验证码或扫码登录；登录后自动提取凭证，也可点右上角「提取凭证」。"
            textSize = 11.5f
            setTextColor(Color.parseColor("#4B647D"))
            setBackgroundColor(Color.parseColor("#EEF7F1"))
            setPadding(dp(14), dp(8), dp(14), dp(8))
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
        }
        root.addView(tipBar)

        progressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 100
            progress = 10
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(3)
            )
        }
        root.addView(progressBar)

        webView = WebView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f
            )
        }
        val cm = CookieManager.getInstance()
        cm.setAcceptCookie(true)
        cm.setAcceptThirdPartyCookies(webView, true)

        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            databaseEnabled = true
            useWideViewPort = true
            loadWithOverviewMode = true
            setSupportZoom(true)
            builtInZoomControls = true
            displayZoomControls = false
            mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
            userAgentString = if (useDesktopUa) {
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
            } else {
                "Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"
            }
        }

        webView.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                progressBar.progress = newProgress
                progressBar.visibility = if (newProgress >= 100) View.GONE else View.VISIBLE
            }
        }

        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                val url = request?.url?.toString() ?: return false
                if (!url.startsWith("http://") && !url.startsWith("https://")) {
                    val scheme = request.url?.scheme?.lowercase() ?: ""
                    val allowedSchemes = setOf(
                        "weixin", "mqqapi", "wtloginmqq", "tim", "qqmusic",
                        "orpheus", "kugou", "kwplayer", "snssdk1128", "luna"
                    )
                    if (scheme in allowedSchemes) {
                        try {
                            val launchIntent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(launchIntent)
                        } catch (_: Exception) {}
                    }
                    return true
                }
                return false
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                super.onPageFinished(view, url)
                val merged = collectMergedCookies()
                if (isAuthCookieReady(platformId, merged)) {
                    finishWithExtractedSession(merged)
                }
            }
        }

        root.addView(webView)
        setContentView(root)

        webView.loadUrl(loginUrl)
        pollActive = true
        handler.postDelayed(pollRunnable, 1500L)
    }

    private fun parseCookieMap(raw: String?, target: LinkedHashMap<String, String>) {
        if (raw.isNullOrBlank()) return
        for (part in raw.split(";")) {
            val idx = part.indexOf('=')
            if (idx <= 0) continue
            val k = part.substring(0, idx).trim()
            val v = part.substring(idx + 1).trim()
            if (k.isNotEmpty() && v.isNotEmpty()) {
                target[k] = v
            }
        }
    }

    private fun collectMergedCookies(): Map<String, String> {
        val cm = CookieManager.getInstance()
        val map = LinkedHashMap<String, String>()
        for (domain in cookieDomains) {
            parseCookieMap(cm.getCookie(domain), map)
        }
        val currentUrl = try { webView.url } catch (_: Exception) { null }
        if (!currentUrl.isNullOrBlank()) {
            parseCookieMap(cm.getCookie(currentUrl), map)
        }
        return map
    }

    private fun isAuthCookieReady(pid: String, cookies: Map<String, String>): Boolean {
        return when (pid) {
            "netease" -> !cookies["MUSIC_U"].isNullOrBlank()
            "qqmusic" -> {
                val hasKey = !cookies["qm_keyst"].isNullOrBlank() ||
                    !cookies["qqmusic_key"].isNullOrBlank() ||
                    !cookies["p_skey"].isNullOrBlank()
                val hasUin = !cookies["uin"].isNullOrBlank() ||
                    !cookies["p_uin"].isNullOrBlank() ||
                    !cookies["wxuin"].isNullOrBlank()
                hasKey && hasUin
            }
            "kugou" -> {
                val hasToken = !cookies["t"].isNullOrBlank() ||
                    !cookies["token"].isNullOrBlank() ||
                    (cookies["KuGoo"]?.contains("t=") == true)
                val hasUid = !cookies["userid"].isNullOrBlank() ||
                    !cookies["KugooID"].isNullOrBlank() ||
                    (cookies["KuGoo"]?.contains("KugooID=") == true)
                hasToken && hasUid
            }
            "kuwo" -> {
                val hasUid = !cookies["userid"].isNullOrBlank() || !cookies["uid"].isNullOrBlank()
                val hasSid = !cookies["websid"].isNullOrBlank() ||
                    !cookies["kw_token"].isNullOrBlank() ||
                    !cookies["t3kwid"].isNullOrBlank()
                hasUid && hasSid
            }
            "qishui" -> {
                !cookies["sessionid"].isNullOrBlank() ||
                    !cookies["sessionid_ss"].isNullOrBlank() ||
                    !cookies["sid_tt"].isNullOrBlank() ||
                    !cookies["uid_tt"].isNullOrBlank()
            }
            else -> cookies.isNotEmpty()
        }
    }

    private fun finishWithExtractedSession(cookieMap: Map<String, String>) {
        if (finishedWithResult) return
        finishedWithResult = true
        pollActive = false
        handler.removeCallbacks(pollRunnable)
        try {
            CookieManager.getInstance().flush()
        } catch (_: Exception) {}

        val js = """
            (function() {
              var out = { docCookie: '', storage: {} };
              try { out.docCookie = document.cookie || ''; } catch(e) {}
              try {
                for (var i = 0; i < localStorage.length; i++) {
                  var k = localStorage.key(i);
                  if (!k) continue;
                  var lk = k.toLowerCase();
                  if (lk.indexOf('token') >= 0 || lk.indexOf('user') >= 0 || lk.indexOf('uid') >= 0 || lk.indexOf('uin') >= 0 || lk.indexOf('nick') >= 0 || lk.indexOf('kugou') >= 0 || lk.indexOf('kuwo') >= 0 || lk.indexOf('qishui') >= 0 || lk.indexOf('luna') >= 0 || lk.indexOf('session') >= 0) {
                    var val = localStorage.getItem(k);
                    if (val && val.length <= 2048) out.storage[k] = val;
                  }
                }
              } catch(e) {}
              return JSON.stringify(out);
            })();
        """.trimIndent()

        val finalUrl = try { webView.url ?: "" } catch (_: Exception) { "" }
        try {
            webView.evaluateJavascript(js) { rawResult ->
                val merged = LinkedHashMap(cookieMap)
                val extraObj = JSONObject()
                try {
                    if (!rawResult.isNullOrBlank() && rawResult != "null") {
                        val unescaped = JSONObject("{\"v\":$rawResult}").optString("v", "")
                        if (unescaped.startsWith("{")) {
                            val parsed = JSONObject(unescaped)
                            parseCookieMap(parsed.optString("docCookie", ""), merged)
                            extraObj.put("storage", parsed.optJSONObject("storage") ?: JSONObject())
                        }
                    }
                } catch (_: Exception) {}

                val cookieStr = merged.entries.joinToString("; ") { "${it.key}=${it.value}" }
                val data = Intent().apply {
                    putExtra(RESULT_COOKIE, cookieStr)
                    putExtra(RESULT_EXTRA_JSON, extraObj.toString())
                    putExtra(RESULT_FINAL_URL, finalUrl)
                }
                setResult(RESULT_OK, data)
                finish()
            }
        } catch (_: Exception) {
            val cookieStr = cookieMap.entries.joinToString("; ") { "${it.key}=${it.value}" }
            val data = Intent().apply {
                putExtra(RESULT_COOKIE, cookieStr)
                putExtra(RESULT_EXTRA_JSON, "{}")
                putExtra(RESULT_FINAL_URL, finalUrl)
            }
            setResult(RESULT_OK, data)
            finish()
        }
    }

    override fun onDestroy() {
        pollActive = false
        handler.removeCallbacks(pollRunnable)
        try {
            webView.destroy()
        } catch (_: Exception) {}
        super.onDestroy()
    }
}
