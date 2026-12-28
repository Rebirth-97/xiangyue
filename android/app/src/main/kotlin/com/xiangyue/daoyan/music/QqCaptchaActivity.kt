package com.xiangyue.daoyan.music

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/**
 * QQ 音乐短信发码的腾讯安全验证（滑块）窗口。
 *
 * 官方 music.login.LoginServer / SendPhoneAuthCode 返回 code=20276 时带上 securityURL，
 * WebView 打开后用户手动完成滑块；滑块通过后服务端已记录验证状态，
 * 客户端只需原样重发 SendPhoneAuthCode 即可拿到 code=0 并真正下发短信。
 *
 * 通过判据（任一命中即回传成功）：
 *  1. 页面内 window.SafetyCaptcha 的成功回调被触发（注入包装 JS）；
 *  2. 页面 URL 跳转到明显的成功页；
 *  3. 用户手动点击「已完成验证」。
 */
class QqCaptchaActivity : Activity() {
    companion object {
        const val EXTRA_URL = "captchaUrl"
        const val RESULT_COOKIE = "cookie"

        private const val PROBE_JS =
            "(function(){try{return String(window.__xyCaptchaDone === true);}catch(e){return 'false';}})()"

        private const val HOOK_JS = """
(function(){
  try {
    window.__xyCaptchaDone = false;
    if (window.__xyWrapped) return;
    var wrap = function(name){
      try {
        var orig = window[name];
        if (typeof orig !== 'function') return;
        window[name] = function(opts){
          try {
            if (opts && typeof opts === 'object') {
              var cb = opts.callback;
              opts.callback = function(r){ window.__xyCaptchaDone = true; try { if (cb) cb(r); } catch(e){} };
              var ok = opts.success;
              if (ok) opts.success = function(r){ window.__xyCaptchaDone = true; try { ok(r); } catch(e){} };
            }
          } catch(e){}
          return orig.apply(this, arguments);
        };
      } catch(e){}
    };
    wrap('SafetyCaptcha');
    wrap('TencentCaptcha');
    wrap('TCaptcha');
    window.__xyWrapped = true;
    var it = setInterval(function(){
      if (typeof window.SafetyCaptcha === 'function' && !window.SafetyCaptcha.__xy) {
        window.SafetyCaptcha.__xy = true;
      }
    }, 400);
    setTimeout(function(){ clearInterval(it); }, 20000);
  } catch(e){}
})();
"""
    }

    private lateinit var webView: WebView
    private lateinit var statusText: TextView
    private val handler = Handler(Looper.getMainLooper())
    private var finished = false
    private var pollActive = false

    private val pollRunnable = object : Runnable {
        override fun run() {
            if (!pollActive || finished || isFinishing) return
            try {
                webView.evaluateJavascript(PROBE_JS) { value ->
                    if (!finished && value != null && value.contains("true")) {
                        finishOk("已通过安全验证")
                    }
                }
            } catch (_: Exception) {
            }
            handler.postDelayed(this, 700L)
        }
    }

    private fun dp(v: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), resources.displayMetrics).toInt()

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val url = intent.getStringExtra(EXTRA_URL) ?: ""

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
            setBackgroundColor(Color.parseColor("#101418"))
            setPadding(dp(12), dp(10), dp(12), dp(10))
        }

        val title = TextView(this).apply {
            text = "QQ 音乐安全验证"
            setTextColor(Color.WHITE)
            textSize = 16f
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        toolbar.addView(title)

        val doneBtn = Button(this).apply {
            text = "已完成验证"
            textSize = 13f
            setOnClickListener { finishOk("已确认完成验证") }
        }
        toolbar.addView(doneBtn)

        val cancelBtn = Button(this).apply {
            text = "取消"
            textSize = 13f
            setOnClickListener { finishCancel() }
        }
        toolbar.addView(cancelBtn)

        statusText = TextView(this).apply {
            text = "请按提示拖动滑块完成安全验证，通过后会自动发送短信"
            setTextColor(Color.parseColor("#444444"))
            textSize = 12f
            setPadding(dp(12), dp(8), dp(12), dp(8))
        }

        webView = WebView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f
            )
            setBackgroundColor(Color.WHITE)
        }

        val settings = webView.settings
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.databaseEnabled = true
        settings.setSupportMultipleWindows(true)
        settings.javaScriptCanOpenWindowsAutomatically = true
        settings.loadsImagesAutomatically = true
        settings.useWideViewPort = true
        settings.loadWithOverviewMode = true
        settings.cacheMode = WebSettings.LOAD_NO_CACHE
        settings.userAgentString =
            "Mozilla/5.0 (Linux; Android 16) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Mobile Safari/537.36"

        webView.webChromeClient = WebChromeClient()
        webView.webViewClient = object : WebViewClient() {
            override fun onPageFinished(view: WebView?, pageUrl: String?) {
                super.onPageFinished(view, pageUrl)
                try {
                    view?.evaluateJavascript(HOOK_JS, null)
                } catch (_: Exception) {
                }
                if (!pollActive) {
                    pollActive = true
                    handler.post(pollRunnable)
                }
                if (pageUrl != null && looksLikeSuccess(pageUrl)) {
                    finishOk("已通过安全验证")
                }
            }

            override fun shouldOverrideUrlLoading(
                view: WebView?,
                url: String?
            ): Boolean {
                if (url != null && looksLikeSuccess(url)) {
                    finishOk("已通过安全验证")
                    return true
                }
                return false
            }
        }

        root.addView(toolbar)
        root.addView(statusText)
        root.addView(webView)
        setContentView(root)

        CookieManager.getInstance().setAcceptCookie(true)
        if (url.isNotEmpty()) {
            webView.loadUrl(url)
        } else {
            statusText.text = "未获取到安全验证地址，请返回重试"
        }
    }

    private fun looksLikeSuccess(url: String): Boolean =
        url.contains("result=0") ||
            url.contains("captcha/success") ||
            url.contains("verify_success") ||
            url.contains("validateok=true") ||
            url.contains("iRet=0")

    private fun collectQqCookie(): String {
        return try {
            val cm = CookieManager.getInstance()
            cm.flush()
            listOf("https://y.qq.com/", "https://u.y.qq.com/", "https://music.qq.com/")
                .mapNotNull { host -> cm.getCookie(host) }
                .joinToString("; ")
        } catch (_: Exception) {
            ""
        }
    }

    private fun finishOk(message: String) {
        if (finished) return
        finished = true
        pollActive = false
        statusText.text = message
        val data = Intent().apply {
            putExtra(RESULT_COOKIE, collectQqCookie())
        }
        setResult(Activity.RESULT_OK, data)
        finish()
    }

    private fun finishCancel() {
        if (finished) return
        finished = true
        pollActive = false
        setResult(Activity.RESULT_CANCELED)
        finish()
    }

    override fun onBackPressed() {
        finishCancel()
    }

    override fun onDestroy() {
        pollActive = false
        handler.removeCallbacksAndMessages(null)
        try {
            webView.stopLoading()
            webView.destroy()
        } catch (_: Exception) {
        }
        super.onDestroy()
    }
}
