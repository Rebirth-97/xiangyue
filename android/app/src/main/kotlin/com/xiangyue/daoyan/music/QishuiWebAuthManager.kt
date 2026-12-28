package com.xiangyue.daoyan.music

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/**
 * 汽水音乐登录管理（纯享乐 App 内完成，不依赖汽水 App 安装，绝不拉起汽水音乐）：
 * 1. 手机号登录：享乐原生手机号框 -> 官方 OAuth Web 页上下文 /oauth/send_code/ 发码
 *    （1108 滑块时弹出享乐内可见容器，由官方页面自身 React 渲染滑块并在验证后自动重试发码）->
 *    /passport/open/web/auth_ticket/sms/ 校验验证码拿 auth_verify_ticket ->
 *    /passport/open/web/ticket/auth/ 换取官方 OAuth code 与登录 Cookie，绝不伪造成功。
 * 2. 抖音一键登录：拉起抖音 App（com.ss.android.ugc.aweme）到前台确认账号环境；用户回到享乐时
 *    自动弹出内嵌官方 OAuth 授权页完成授权（或拦截 ticket/auth 的 redirect_url）拿到真实 code。
 * 3. 身份与歌单链路：用 WebView Cookie 查抖音当前会话资料获取 uid，并通过官方 AppLog 设备注册
 *    为享乐获取独立 install_id，使 /luna/user/playlist、/luna/playlist/detail 免 TicketGuard 拉取。
 */
@SuppressLint("SetJavaScriptEnabled", "AddJavascriptInterface")
class QishuiWebAuthManager(
    private val activity: Activity,
    private val mainHandler: Handler
) {
    companion object {
        const val CLIENT_KEY = "awqcjhzz0qmqvi7i"
        const val REDIRECT_URI = "https://open.douyin.com/oauth/authorize/callback/"
        const val OAUTH_BASE = "https://open.douyin.com/platform/oauth/mobile/auth"
        const val DOUYIN_PKG = "com.ss.android.ugc.aweme"
        const val PREFS = "qishui_web_auth_mgr"
        private val PHONE_RE = Regex("^1\\d{10}$")
        private val CODE_RE = Regex("^\\d{4,6}$")
        private val UID_RE = Regex("^\\d{5,25}$")

        private const val JS_COMMON = """
function xor5(str) {
  var b = new TextEncoder().encode(String(str)), o = '';
  for (var i = 0; i < b.length; i++) { o += (b[i] ^ 5).toString(16); }
  return o;
}
function csrf() {
  var m = document.cookie.match(/(?:^|;\s*)passport_csrf_token=([^;]*)/);
  return m ? decodeURIComponent(m[1]) : '';
}
function encForm(o) {
  var a = [];
  for (var k in o) {
    if (o[k] === undefined || o[k] === null) continue;
    a.push(encodeURIComponent(k) + '=' + encodeURIComponent(String(o[k])));
  }
  return a.join('&');
}
async function postForm(u, o) {
  var h = {'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', 'x-tt-passport-csrf-token': csrf()};
  var r = await fetch(u, {method: 'POST', credentials: 'include', headers: h, body: encForm(o)});
  var t = await r.text();
  try { return JSON.parse(t); } catch (e) { return {parseErr: true, raw: t.slice(0, 160)}; }
}
function norm(j) {
  j = j || {};
  var d = (j.data && typeof j.data === 'object') ? j.data : {};
  var raw = (j.error_code !== undefined) ? j.error_code : (d.error_code !== undefined ? d.error_code : (j.status_code !== undefined ? j.status_code : null));
  var code = raw !== null && raw !== '' && !isNaN(Number(raw)) ? Number(raw) : (j.message === 'success' ? 0 : -999);
  var ok = (code === 0) || (j.message === 'success' && code === -999);
  var msg = d.description || j.description || j.status_msg || d.status_msg || '';
  var vcd = j.verify_center_decision_conf || d.verify_center_decision_conf || null;
  return {ok: ok, code: code, msg: String(msg || ''), vcd: vcd};
}
function codeFromUrl(u) {
  if (!u) return '';
  try {
    var c = new URL(u, location.origin).searchParams.get('code');
    if (c) return c;
  } catch (e) {}
  var m = String(u).match(/[?&]code=([^&]+)/);
  return m ? decodeURIComponent(m[1]) : '';
}
"""
    }

    private val prefs by lazy { activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE) }

    private var overlayRoot: LinearLayout? = null
    private var headerTitle: TextView? = null
    private var webView: WebView? = null
    private var currentAuthUrl: String = ""
    private var currentState: String = ""

    private val jsCallbacks = ConcurrentHashMap<String, (JSONObject) -> Unit>()

    // 手机号发码与验证码提交状态
    @Volatile
    private var smsOpActive = false
    private var activeSmsResult: MethodChannel.Result? = null
    private var captchaPollRunnable: Runnable? = null
    private var overlayCancelAction: (() -> Unit)? = null

    // 抖音一键登录状态
    private var pendingDouyinResult: MethodChannel.Result? = null
    private var awaitingReturnFromDouyin = false
    private var launchedDouyinAt = 0L
    private var douyinDeadline = 0L
    private var douyinFinishing = false
    private var douyinPollRunnable: Runnable? = null
    private var timeoutCheckRunnable: Runnable? = null

    private val density: Float get() = activity.resources.displayMetrics.density
    private fun dp(v: Int): Int = (v * density).toInt()

    inner class QishuiJsBridge {
        @JavascriptInterface
        fun postResult(id: String, payload: String) {
            mainHandler.post {
                val cb = jsCallbacks.remove(id) ?: return@post
                try {
                    cb(JSONObject(payload))
                } catch (e: Exception) {
                    cb(errorJson("网页返回结果解析失败"))
                }
            }
        }
    }

    private fun errorJson(msg: String): JSONObject = JSONObject().put("ok", false).put("error", msg)
    private fun smsFail(msg: String): JSONObject = JSONObject().put("ok", false).put("message", msg)

    private fun decodeJsString(raw: String?): String {
        if (raw.isNullOrBlank() || raw == "null") return ""
        return try { JSONArray("[$raw]").optString(0, "") } catch (_: Exception) { "" }
    }

    private fun buildAuthUrl(): String {
        val st = UUID.randomUUID().toString().replace("-", "")
        currentState = st
        val ru = URLEncoder.encode(REDIRECT_URI, "UTF-8")
        return "$OAUTH_BASE?client_key=$CLIENT_KEY&response_type=code&scope=user_info&redirect_uri=$ru&state=$st&from=opensdk"
    }

    private fun ensureOverlayViews() {
        if (webView != null && overlayRoot != null) return
        val root = LinearLayout(activity)
        root.orientation = LinearLayout.VERTICAL
        root.setBackgroundColor(Color.WHITE)
        root.visibility = View.INVISIBLE
        root.elevation = 48f
        root.fitsSystemWindows = true

        val header = LinearLayout(activity)
        header.orientation = LinearLayout.HORIZONTAL
        header.gravity = Gravity.CENTER_VERTICAL
        header.setPadding(dp(14), dp(10), dp(12), dp(10))

        val tv = TextView(activity)
        tv.text = "汽水音乐官方授权"
        tv.textSize = 14.5f
        tv.setTextColor(Color.parseColor("#161823"))
        tv.setTypeface(null, Typeface.BOLD)
        header.addView(tv, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))

        val cancelTv = TextView(activity)
        cancelTv.text = "关闭"
        cancelTv.textSize = 14f
        cancelTv.setTextColor(Color.parseColor("#FE2C55"))
        cancelTv.setPadding(dp(12), dp(4), dp(4), dp(4))
        cancelTv.setOnClickListener { onOverlayCancelClicked() }
        header.addView(cancelTv)

        root.addView(header, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT))

        val divider = View(activity)
        divider.setBackgroundColor(Color.parseColor("#EFEFEF"))
        root.addView(divider, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(1)))

        val wv = WebView(activity)
        wv.settings.javaScriptEnabled = true
        wv.settings.domStorageEnabled = true
        wv.settings.databaseEnabled = true
        wv.settings.useWideViewPort = true
        wv.settings.loadWithOverviewMode = true
        wv.settings.builtInZoomControls = false
        wv.settings.displayZoomControls = false
        wv.settings.mediaPlaybackRequiresUserGesture = false
        wv.settings.javaScriptCanOpenWindowsAutomatically = true
        wv.settings.cacheMode = WebSettings.LOAD_DEFAULT
        // 默认 WebView UA 保留 Chrome/Mobile 标识，去掉 wv 标记使官方页面与风控按标准移动浏览器处理
        wv.settings.userAgentString = wv.settings.userAgentString.replace("; wv", "").replace("Version/4.0 ", "")

        val cm = CookieManager.getInstance()
        cm.setAcceptCookie(true)
        cm.setAcceptThirdPartyCookies(wv, true)

        wv.addJavascriptInterface(QishuiJsBridge(), "__QsBridge")
        wv.webChromeClient = WebChromeClient()
        wv.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                return handleInterceptedUrl(request.url?.toString() ?: "")
            }
            @Deprecated("Deprecated in Java")
            override fun shouldOverrideUrlLoading(view: WebView, url: String): Boolean {
                return handleInterceptedUrl(url)
            }
        }
        root.addView(wv, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))

        val content = activity.findViewById<ViewGroup>(android.R.id.content)
        content.addView(root, FrameLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.MATCH_PARENT))

        overlayRoot = root
        headerTitle = tv
        webView = wv
    }

    private fun handleInterceptedUrl(url: String): Boolean {
        if (url.startsWith("https://open.douyin.com/oauth/authorize/callback/") || url.contains("/oauth/authorize/callback/")) {
            val uri = runCatching { Uri.parse(url) }.getOrNull()
            val code = uri?.getQueryParameter("code")?.trim() ?: ""
            if (code.isNotEmpty()) {
                if (pendingDouyinResult != null) {
                    mainHandler.post { finishDouyinWithCode(code) }
                }
                return true
            }
        }
        val scheme = Uri.parse(url).scheme?.lowercase() ?: ""
        if (scheme != "https" && scheme != "http") return true
        return false
    }

    private fun showOverlay(title: String, onCancel: (() -> Unit)?) {
        ensureOverlayViews()
        overlayCancelAction = onCancel
        headerTitle?.text = title
        overlayRoot?.visibility = View.VISIBLE
        overlayRoot?.bringToFront()
    }

    private fun hideOverlay() {
        overlayCancelAction = null
        overlayRoot?.visibility = View.INVISIBLE
    }

    private fun onOverlayCancelClicked() {
        val cb = overlayCancelAction
        overlayCancelAction = null
        if (cb != null) {
            cb()
        } else if (pendingDouyinResult != null) {
            cancelDouyinFlow(userCancelled = true)
        } else {
            hideOverlay()
        }
    }

    private fun ensureOfficialPage(forceReload: Boolean, cb: (Boolean) -> Unit) {
        ensureOverlayViews()
        val wv = webView ?: run { cb(false); return }
        val curUrl = wv.url ?: ""
        val needLoad = forceReload || currentAuthUrl.isEmpty() || !curUrl.startsWith("https://open.douyin.com/platform/oauth/")
        val targetUrl = if (needLoad) {
            buildAuthUrl().also {
                currentAuthUrl = it
                wv.loadUrl(it)
            }
        } else {
            currentAuthUrl
        }
        if (!targetUrl.contains("open.douyin.com")) {
            cb(false)
            return
        }
        val started = System.currentTimeMillis()
        val check = object : Runnable {
            override fun run() {
                if (webView == null) { cb(false); return }
                wv.evaluateJavascript("(document.readyState === 'complete' && typeof window.bdms === 'object') ? 'ready' : 'loading'") { raw ->
                    val st = decodeJsString(raw)
                    if (st == "ready") {
                        cb(true)
                    } else if (System.currentTimeMillis() - started > 28000L) {
                        wv.evaluateJavascript("document.readyState") { r2 ->
                            cb(decodeJsString(r2) == "complete")
                        }
                    } else {
                        mainHandler.postDelayed(this, 350L)
                    }
                }
            }
        }
        mainHandler.postDelayed(check, 400L)
    }

    private fun runJsAsync(body: String, timeoutMs: Long = 35000L, cb: (JSONObject) -> Unit) {
        ensureOverlayViews()
        val wv = webView ?: run { cb(errorJson("内嵌网页未就绪")); return }
        val id = "cb" + UUID.randomUUID().toString().replace("-", "").take(12)
        jsCallbacks[id] = cb
        val script = """
(function(){
  var done = false;
  function send(o){ if(done) return; done=true; try{ window.__QsBridge.postResult(${JSONObject.quote(id)}, JSON.stringify(o || {})); }catch(e){} }
  Promise.resolve().then(function(){ return (async function(){
$body
  })(); }).then(function(r){ send(r || {ok:true}); }, function(e){ send({ok:false, error: String(e && (e.message || e) || e)}); });
})();
"""
        wv.evaluateJavascript(script, null)
        mainHandler.postDelayed({
            val pending = jsCallbacks.remove(id)
            if (pending != null) pending(errorJson("官方网页响应超时，请检查网络后重试"))
        }, timeoutMs)
    }

    // ==================== 对外接口 ====================

    fun sendSmsCode(phone: String, result: MethodChannel.Result) {
        val p = phone.trim()
        if (!PHONE_RE.matches(p)) {
            result.success(smsFail("请先输入正确的 11 位中国大陆手机号").toString())
            return
        }
        if (smsOpActive) {
            result.success(smsFail("上一步短信验证操作尚未结束，请稍候或先关闭弹窗").toString())
            return
        }
        smsOpActive = true
        activeSmsResult = result

        // 每次重新发码开启干净会话（仅清理抖音域 Cookie，绝不影响其它平台 WebView 会话）
        runCatching {
            val cm = CookieManager.getInstance()
            cm.setCookie("https://open.douyin.com", "sessionid=; Max-Age=0; path=/")
            cm.setCookie("https://open.douyin.com", "sessionid_ss=; Max-Age=0; path=/")
            cm.setCookie("https://www.douyin.com", "sessionid=; Domain=.douyin.com; Max-Age=0; path=/")
            cm.setCookie("https://www.douyin.com", "sessionid_ss=; Domain=.douyin.com; Max-Age=0; path=/")
            cm.flush()
        }

        ensureOfficialPage(forceReload = true) { ready ->
            if (!smsOpActive) return@ensureOfficialPage
            if (!ready) {
                replySms(smsFail("官方授权页加载失败（网络异常），请稍后重试"))
                return@ensureOfficialPage
            }
            runJsAsync("""
${JS_COMMON}
var j = await postForm('https://open.douyin.com/oauth/send_code/?is_vcd=1&aid=1128', {
  mobile: xor5('+86' + ${JSONObject.quote(p)}),
  type: xor5('27'),
  mix_mode: 1,
  aid: 1128
});
var n = norm(j);
if (n.ok) return {sent: true};
if (n.code === 1108 || n.vcd) return {needCaptcha: true};
return {sent: false, code: n.code, error: n.msg || ('发码失败(' + n.code + ')')};
""", timeoutMs = 25000L) { res ->
                if (!smsOpActive) return@runJsAsync
                if (res.optBoolean("sent")) {
                    replySms(JSONObject().put("ok", true).put("message", "短信验证码已通过抖音官方授权通道真实发出，请查收后在下方输入 4 位验证码并点击登录"))
                } else if (res.optBoolean("needCaptcha")) {
                    startCaptchaSendFlow(p)
                } else {
                    replySms(smsFail(res.optString("error", "发送验证码失败，请稍后重试")))
                }
            }
        }
    }

    private fun replySms(obj: JSONObject) {
        if (!smsOpActive && activeSmsResult == null) return
        smsOpActive = false
        captchaPollRunnable?.let { mainHandler.removeCallbacks(it) }
        captchaPollRunnable = null
        val r = activeSmsResult
        activeSmsResult = null
        hideOverlay()
        runCatching { r?.success(obj.toString()) }
    }

    private fun startCaptchaSendFlow(phone: String) {
        showOverlay("官方安全滑块验证（滑块通过后自动发送短信）") {
            runCatching { webView?.evaluateJavascript("window.__qsSmsCancelled = true; '1'", null) }
            replySms(smsFail("已取消官方安全验证，未发送短信验证码"))
        }

        // 确保页面干净加载官方 mobile/auth，利用官方 React 自身逻辑渲染滑块和重试发码
        ensureOfficialPage(forceReload = true) { ready ->
            if (!smsOpActive) return@ensureOfficialPage
            if (!ready) {
                replySms(smsFail("官方验证页加载超时，请稍后重试"))
                return@ensureOfficialPage
            }
            val setupJs = """
${JS_COMMON}
window.__qsSmsSent = false;
window.__qsSmsErr = '';
window.__qsSmsSetupDone = true;
(function(){
  if (!window.__qsFetchHooked) {
    window.__qsFetchHooked = true;
    var of = window.fetch;
    window.fetch = function() {
      var args = arguments;
      var url = String((args[0] && args[0].url) ? args[0].url : args[0]);
      return of.apply(this, args).then(function(resp){
        try {
          if (url.indexOf('/oauth/send_code/') >= 0) {
            resp.clone().text().then(function(t){
              try {
                var j = JSON.parse(t); var n = norm(j);
                if (n.ok) { window.__qsSmsSent = true; }
                else if (n.code !== 1108 && !n.vcd) { window.__qsSmsErr = n.msg || ('发码失败(' + n.code + ')'); }
              } catch(e){}
            });
          }
        } catch(e){}
        return resp;
      });
    };
    var oOpen = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function(m, u) {
      this.__qsUrl = String(u || '');
      this.addEventListener('load', function(){
        try {
          if (this.__qsUrl.indexOf('/oauth/send_code/') >= 0) {
            var j = JSON.parse(this.responseText); var n = norm(j);
            if (n.ok) { window.__qsSmsSent = true; }
            else if (n.code !== 1108 && !n.vcd) { window.__qsSmsErr = n.msg || ('发码失败(' + n.code + ')'); }
          }
        } catch(e){}
      });
      return oOpen.apply(this, arguments);
    };
  }

  function setNativeVal(el, val){
    var desc = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value');
    if (desc && desc.set) desc.set.call(el, val); else el.value = val;
    el.dispatchEvent(new Event('input', {bubbles: true}));
    el.dispatchEvent(new Event('change', {bubbles: true}));
  }
  function clickTextExact(texts) {
    var els = document.querySelectorAll('button, div, span');
    for (var i = 0; i < els.length; i++) {
      var el = els[i];
      if (el.children.length > 0) continue;
      var t = (el.innerText || el.textContent || '').trim();
      if (texts.indexOf(t) < 0) continue;
      var r = el.getBoundingClientRect();
      if (r.width < 5 || r.height < 5) continue;
      var target = el.closest('button') || el;
      try { target.click(); } catch(e) {}
      return true;
    }
    return false;
  }

  var phoneEl = document.querySelector('input[placeholder="请输入手机号"]') || document.querySelector('input[type="tel"]');
  if (phoneEl) setNativeVal(phoneEl, ${JSONObject.quote(phone)});

  var tries = 0;
  var timer = setInterval(function(){
    if (window.__qsSmsCancelled || window.__qsSmsSent) { clearInterval(timer); return; }
    tries++;
    if (tries > 220) { clearInterval(timer); window.__qsSmsErr = '安全验证超时未完成'; return; }
    // 官方协议确认弹窗：自动点「同意」让发码继续
    clickTextExact(['同意并继续', '同意', '我已阅读并同意']);
    if (tries === 2 || (tries > 5 && tries % 15 === 0 && !window.__qsSmsSent)) {
      var cd = false;
      var els = document.querySelectorAll('button, div, span');
      for (var k = 0; k < els.length; k++) {
        var tt = (els[k].innerText || '').trim();
        if (/^\d+s$/.test(tt)) { cd = true; break; }
      }
      if (cd) { window.__qsSmsSent = true; clearInterval(timer); return; }
      // 若尚未进入倒计时且滑块未弹出，重试点发送验证码
      var captchaOpen = document.body.innerText.indexOf('安全验证') >= 0 || document.querySelector('[id*=captcha], [class*=captcha], [id*=verify] iframe') != null;
      if (!captchaOpen) clickTextExact(['发送验证码']);
    }
  }, 600);
  return {started: true};
"""
            runJsAsync(setupJs, timeoutMs = 15000L) { }

            val poll = object : Runnable {
                override fun run() {
                    if (!smsOpActive) return
                    wvEvalString("(function(){ var els=document.querySelectorAll('button, div, span'); var cd=false; for(var i=0;i<els.length;i++){ var t=(els[i].innerText||'').trim(); if(/^\\d+s$/.test(t)){ cd=true; break; } } return JSON.stringify({sent: !!window.__qsSmsSent || cd, err: window.__qsSmsErr || ''}); })()") { raw ->
                        if (!smsOpActive) return@wvEvalString
                        try {
                            val m = JSONObject(raw.ifEmpty { "{}" })
                            if (m.optBoolean("sent")) {
                                replySms(JSONObject().put("ok", true).put("message", "滑块验证通过，短信验证码已由抖音官方通道真实发出，请查收后输入验证码"))
                                return@wvEvalString
                            } else if (m.optString("err").isNotEmpty()) {
                                replySms(smsFail(m.optString("err")))
                                return@wvEvalString
                            }
                        } catch (_: Exception) {}
                        mainHandler.postDelayed(this, 900L)
                    }
                }
            }
            captchaPollRunnable = poll
            mainHandler.postDelayed(poll, 1000L)
        }
    }

    private fun wvEvalString(js: String, cb: (String) -> Unit) {
        val wv = webView ?: run { cb(""); return }
        wv.evaluateJavascript(js) { raw -> cb(decodeJsString(raw)) }
    }

    fun loginWithSms(phone: String, code: String, result: MethodChannel.Result) {
        val p = phone.trim()
        val c = code.trim()
        if (!PHONE_RE.matches(p)) {
            result.success(errorJson("请先输入正确的 11 位手机号").toString())
            return
        }
        if (!CODE_RE.matches(c)) {
            result.success(errorJson("请先输入收到的 4–6 位短信验证码后再登录，未输入验证码绝不会判定登录成功").toString())
            return
        }
        if (smsOpActive) {
            result.success(errorJson("正在处理其它短信验证操作，请稍候").toString())
            return
        }
        smsOpActive = true
        activeSmsResult = result
        // 后台直接用官方网页上下文校验（保持透明不遮挡面板），滑块验证发码时才展示可见覆盖层
        ensureOfficialPage(forceReload = false) { ready ->
            if (!smsOpActive) return@ensureOfficialPage
            if (!ready) {
                replySms(errorJson("官方授权页加载失败，请先点击「获取验证码」完成发码流程"))
                return@ensureOfficialPage
            }
            runJsAsync("""
function codeFromUrl(u) {
  if (!u) return '';
  try { var c = new URL(u, location.origin).searchParams.get('code'); if (c) return c; } catch (e) {}
  var m = String(u).match(/[?&]code=([^&]+)/);
  return m ? decodeURIComponent(m[1]) : '';
}
function getWpReq(){
  if (window.__qsWpReq && window.__qsWpReq.m && typeof window.__qsWpReq.m[21468] === 'function') return window.__qsWpReq;
  var arr = window.webpackChunkmobile_web_auth;
  if (!arr || typeof arr.push !== 'function') throw new Error('官方页面模块尚未加载完成，请稍后重试');
  var got = null;
  arr.push([[97531], {97531001: function(){ return 1; }}, function(r){ got = r; }]);
  if (got) window.__qsWpReq = got;
  if (!got || !got.m || typeof got.m[21468] !== 'function') throw new Error('未找到官方授权 SDK 模块，请刷新页面后重试');
  return got;
}
var req = getWpReq();
var svMod = req(21468);
var SV = svMod.sv || svMod.default;
if (typeof SV !== 'function') return {ok: false, error: '官方 Passport SDK 客户端不可用'};
var P = window.__qsOfficialP;
if (!P) {
  P = new SV({aid: 1128, appKey: 'a3103d458eeefb45', scope: 'web', isBoe: window.location.hostname.indexOf('boe') >= 0, generalParams: {is_vcd: 1}, hcSwitch: false});
  window.__qsOfficialP = P;
}
var emMod = req(78637);
var encFn = ((emMod && emMod.default) ? emMod.default : emMod).encryptParams;
if (typeof encFn !== 'function') return {ok: false, error: '官方参数加密模块不可用'};
var UMod = req(60965);
var Uw = UMod.w;
var UE = UMod.E || {};

function briefErr(e){
  var src = (e && typeof e === 'object') ? e : {};
  var rd = (src.rawData && src.rawData.data && typeof src.rawData.data === 'object') ? src.rawData.data : {};
  var ec = src.error_code != null ? src.error_code : (rd.error_code != null ? rd.error_code : null);
  var desc = src.description || src.status_msg || rd.description || (ec != null ? ('code=' + ec) : (src.message || '官方请求失败'));
  return {error_code: ec, description: String(desc), vcd: src.verify_center_decision_conf || rd.verify_center_decision_conf || null};
}

// 1. 官方手机号+验证码登录换 auth_verify_ticket（官方 Mt 组件提交逻辑逐字一致）
var phone = ${JSONObject.quote(p)};
var code = ${JSONObject.quote(c)};
var smsParams = encFn({code: code, mobile: '+86' + phone, mix_mode: 1, need_multi_account: true}, ['mobile', 'code']);
var ta = null;
try {
  ta = await P.request({url: '/passport/open/web/auth_ticket/sms/', method: 'POST', headers: {}, params: smsParams});
} catch (e0) {
  var b0 = briefErr(e0);
  var msg0 = b0.description || ('短信验证码错误或已过期(' + b0.error_code + ')');
  if (b0.vcd) msg0 = '官方要求完成滑块安全验证，请重新点击获取验证码通过滑块后再登录';
  return {ok: false, code: b0.error_code, error: msg0};
}
var rawTi = (ta && ta.ticket_info !== undefined) ? ta.ticket_info : ((ta && ta.data) ? ta.data.ticket_info : null);
if (typeof rawTi === 'string') { try { rawTi = JSON.parse(rawTi); } catch(e){} }
var list = Array.isArray(rawTi) ? rawTi : [];
var accs = list.filter(function(x){
  if (!x || !x.auth_verify_ticket) return false;
  return x.account_type === 1 || x.account_type === 2 || (x.account_type === 3 && !!x.business_account_is_active);
});
if (!accs.length) {
  return {ok: false, error: list.length ? '验证码校验未返回可用的主账号授权票据' : '该手机号未注册抖音账号，请先用抖音 App 注册后再导入汽水音乐'};
}
var acc = accs[0];
var ticket = String(acc.auth_verify_ticket);
var uidCands = [];
function pushUid(v){ v = String(v || ''); if (/^\\d{5,25}$/.test(v) && uidCands.indexOf(v) < 0) uidCands.push(v); }
pushUid(acc.uid || acc.user_id || (acc.id && /^\\d+$/.test(String(acc.id)) ? acc.id : ''));

// 2. 官方 setLoginUser -> le.authInfo（官方 10056 客户端，data JSON 与响应拦截器完全一致）
var ce = window.__qsAuthInfoClient;
if (!ce) {
  var Ay = req(10056).Ay;
  ce = new Ay();
  ce.config({headers: {}});
  ce.interceptors.response.use(function(r){ return r && r.data; });
  window.__qsAuthInfoClient = ce;
}
var scopeParam = (typeof UE.scope === 'string' && UE.scope) ? UE.scope : 'user_info';
var optParam = (typeof UE.optionalScope === 'string') ? UE.optionalScope : '';
var optParts = optParam.split(',');
var optMap = {}, optKeys = [];
for (var i = 0; i + 1 < optParts.length; i += 2) {
  var ov = Number(optParts[i + 1]);
  if (!isNaN(ov) && optParts[i]) { optMap[optParts[i]] = ov; optKeys.push(optParts[i]); }
}
var reqAll = scopeParam.split(',').filter(function(x){ return x && optKeys.indexOf(x) < 0; });
var allScopes = reqAll.concat(optKeys).filter(function(x){ return x !== 'skip_auth_confirm'; });
var scopeForInfo = allScopes.join(',') || 'user_info';
var ai = null;
try {
  ai = await ce.request({
    url: '/aweme/v1/open/auth/info/v4/',
    method: 'POST',
    data: {
      client_key: Uw('client_key') || '',
      scope: scopeForInfo,
      template_ids: UE.template_ids != null ? UE.template_ids : '',
      comment_id: UE.comment_id != null ? UE.comment_id : '',
      auth_container: 3,
      source_from: UE.from === 'opensdk' ? 'SDK' : 'EXTERNAL_H5',
      without_login: false,
      aid: 1128,
      extra: UE.open_extra != null ? UE.open_extra : '',
      auth_verify_ticket: ticket
    }
  });
} catch(eai) {}
var od = (ai && ai.status_code === 0 && ai.open_data) ? ai.open_data : {};
if (od && (od.user_info || od.user)) {
  var uo = od.user_info || od.user || {};
  pushUid(uo.uid || uo.user_id);
}

// 3. 官方 xe + 默认勾选状态计算 scope
var scopeInfoMap = (od.scope_info && od.scope_info.scopes) || {};
var scopeItems = [];
var sli = od.scope_level_info || {};
var levels = [];
if (sli.basic_scopes) levels.push(sli.basic_scopes);
if (sli.medium_scopes) levels.push(sli.medium_scopes);
if (sli.high_scopes) levels.push(sli.high_scopes);
levels.forEach(function(lv){
  var noAuth = lv.no_auth_scopes || {};
  var content = Array.isArray(lv.content) ? lv.content : [];
  reqAll.forEach(function(d){
    if (content.indexOf(d) >= 0 && !(d in noAuth) && scopeInfoMap[d]) scopeItems.push({key: d, isChecked: true, type: 'scope'});
  });
  optKeys.forEach(function(d){
    if (content.indexOf(d) >= 0 && !(d in noAuth) && scopeInfoMap[d]) scopeItems.push({key: d, isChecked: !!optMap[d], type: 'scope'});
  });
});
var hasUserInfo = scopeItems.some(function(x){ return x.key === 'user_info'; });
var selKeys = scopeItems.filter(function(x){ return x.type === 'scope' && x.isChecked; }).map(function(x){ return x.key; });
if (hasUserInfo && selKeys.indexOf('user_info') < 0) selKeys.push('user_info');
var scope = selKeys.length ? selKeys.join(',') : 'user_info';

// 4. 官方 ScopeAuth 确认授权 oe() -> P.request(ticket/auth)，字段、类型与 undefined 键完全照搬官方字面量
var h = {
  client_key: Uw('client_key') || '',
  scope: scope,
  source: 'webview',
  state: Uw('state') || '',
  redirect_uri: Uw('redirect_uri') || '',
  aid: 1128,
  mix_mode: 1,
  skip_confirm: false,
  sign: Uw('signature'),
  response_type: Uw('response_type') || 'code',
  action_list: Uw('action_list') || '',
  app_identity: Uw('app_identity'),
  device_platform: Uw('device_platform'),
  extra_info: '',
  auth_verify_ticket: ticket
};
var tr = null;
try {
  tr = await P.request({url: '/passport/open/web/ticket/auth/', method: 'POST', headers: {}, params: h});
} catch (etf) {
  var bt = briefErr(etf);
  var msgT = bt.description ? ('官方授权签发失败：' + bt.description) : ('官方授权签发失败(' + (bt.error_code != null ? bt.error_code : 'unknown') + ')');
  if (bt.vcd) msgT = '官方授权需要滑块安全验证：' + msgT;
  return {ok: false, code: bt.error_code, error: msgT};
}
var redirectUrl = (tr && (tr.redirect_url || (tr.data && tr.data.redirect_url))) || '';
var oauthCode = codeFromUrl(redirectUrl);
if (!oauthCode) return {ok: false, error: '官方授权接口未返回 code，未判定登录成功'};
return {ok: true, oauthCode: oauthCode, uidCands: uidCands, accName: acc.name || acc.nickname || ''};
""", timeoutMs = 55000L) { jsRes ->
                if (!smsOpActive) return@runJsAsync
                if (!jsRes.optBoolean("ok")) {
                    replySms(errorJson(jsRes.optString("error", "短信验证码登录失败")))
                    return@runJsAsync
                }
                val oauthCode = jsRes.optString("oauthCode")
                val cands = mutableListOf<String>()
                val arr = jsRes.optJSONArray("uidCands") ?: JSONArray()
                for (i in 0 until arr.length()) arr.optString(i)?.let { cands.add(it) }
                val accName = jsRes.optString("accName")
                hideOverlay()
                Thread {
                    val session = buildVerifiedSession(oauthCode, cands, accName, "phone_web")
                    mainHandler.post { replySms(session) }
                }.start()
            }
        }
    }

    // ==================== 抖音一键登录（拉起抖音 App） ====================

    fun startDouyinLogin(timeoutSec: Int, result: MethodChannel.Result) {
        ensureOverlayViews()
        cancelDouyinFlow(userCancelled = false, replyOld = true)
        val launchIntent = activity.packageManager.getLaunchIntentForPackage(DOUYIN_PKG)
        if (launchIntent == null) {
            result.success(JSONObject().put("ok", false)
                .put("error", "本机未安装抖音 App（$DOUYIN_PKG），无法拉起抖音一键登录。可改用下方「手机号验证码登录」，无需安装汽水音乐 App。").toString())
            return
        }
        pendingDouyinResult = result
        douyinFinishing = false
        douyinDeadline = System.currentTimeMillis() + timeoutSec * 1000L
        awaitingReturnFromDouyin = true
        launchedDouyinAt = System.currentTimeMillis()
        try {
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            activity.startActivity(launchIntent)
        } catch (e: Exception) {
            val r = pendingDouyinResult
            pendingDouyinResult = null
            r?.success(JSONObject().put("ok", false).put("error", "拉起抖音 App 失败：${e.message ?: "系统拒绝启动"}").toString())
            return
        }
        startDouyinTimeoutCheck()
    }

    private fun startDouyinTimeoutCheck() {
        timeoutCheckRunnable?.let { mainHandler.removeCallbacks(it) }
        val r = object : Runnable {
            override fun run() {
                if (pendingDouyinResult == null) return
                if (System.currentTimeMillis() > douyinDeadline && !douyinFinishing) {
                    cancelDouyinFlow(userCancelled = false, timeout = true)
                    return
                }
                mainHandler.postDelayed(this, 1500L)
            }
        }
        timeoutCheckRunnable = r
        mainHandler.postDelayed(r, 1500L)
    }

    fun onHostResume() {
        if (!awaitingReturnFromDouyin || pendingDouyinResult == null) return
        if (System.currentTimeMillis() - launchedDouyinAt < 1800L) return
        awaitingReturnFromDouyin = false
        showOverlay("汽水音乐 · 抖音一键授权（官方授权页）") {
            cancelDouyinFlow(userCancelled = true)
        }
        ensureOfficialPage(forceReload = true) { ready ->
            if (pendingDouyinResult == null || douyinFinishing) return@ensureOfficialPage
            if (!ready) {
                cancelDouyinFlow(userCancelled = false, customError = "官方授权页加载失败，未获取到授权码")
                return@ensureOfficialPage
            }
            val setupJs = """
window.__qsOauthDone = '';
(function(){
  if (!window.__qsOauthHooked) {
    window.__qsOauthHooked = true;
    function grab(txt){
      try {
        var j = JSON.parse(txt);
        var d = (j && j.data && typeof j.data === 'object') ? j.data : {};
        var ru = (j && j.redirect_url) || d.redirect_url || '';
        var m = ru ? String(ru).match(/[?&]code=([^&]+)/) : null;
        if (m && m[1]) window.__qsOauthDone = decodeURIComponent(m[1]);
      } catch(e){}
    }
    var of = window.fetch;
    window.fetch = function(){
      var args = arguments;
      var u = String((args[0] && args[0].url) ? args[0].url : args[0]);
      return of.apply(this, args).then(function(resp){
        try { if (u.indexOf('/passport/open/web/ticket/auth/') >= 0) resp.clone().text().then(grab); } catch(e){}
        return resp;
      });
    };
    var oOpen = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function(m, u){
      this.__qsUrl = String(u || '');
      this.addEventListener('load', function(){ try { if (this.__qsUrl.indexOf('/passport/open/web/ticket/auth/') >= 0) grab(this.responseText); } catch(e){} });
      return oOpen.apply(this, arguments);
    };
  }
  if (!window.__qsAutoAuthTimer) {
    window.__qsAutoAuthTimer = setInterval(function(){
      if (window.__qsOauthDone) { clearInterval(window.__qsAutoAuthTimer); window.__qsAutoAuthTimer = null; return; }
      var btns = document.querySelectorAll('button');
      for (var i = 0; i < btns.length; i++) {
        var t = (btns[i].innerText || '').trim();
        if (/^(同意授权|一键授权|确认授权|确认)$/.test(t) && !btns[i].disabled) {
          try { btns[i].click(); } catch(e){}
          break;
        }
      }
    }, 1600);
  }
  'ok';
})();
"""
            webView?.evaluateJavascript(setupJs, null)
            startDouyinPoll()
        }
    }

    private fun startDouyinPoll() {
        douyinPollRunnable?.let { mainHandler.removeCallbacks(it) }
        val r = object : Runnable {
            override fun run() {
                if (pendingDouyinResult == null || douyinFinishing) return
                wvEvalString("window.__qsOauthDone || ''") { code ->
                    if (pendingDouyinResult == null || douyinFinishing) return@wvEvalString
                    if (code.isNotEmpty() && code.length >= 8) {
                        finishDouyinWithCode(code)
                    } else {
                        mainHandler.postDelayed(this, 1000L)
                    }
                }
            }
        }
        douyinPollRunnable = r
        mainHandler.postDelayed(r, 1000L)
    }

    private fun finishDouyinWithCode(oauthCode: String) {
        if (douyinFinishing || pendingDouyinResult == null) return
        douyinFinishing = true
        douyinPollRunnable?.let { mainHandler.removeCallbacks(it) }
        timeoutCheckRunnable?.let { mainHandler.removeCallbacks(it) }
        hideOverlay()
        val cands = mutableListOf<String>()
        // 先尝试从当前页面 URL state 上下文里快速拿候选；最终以服务端 session cookie 查到的身份为准
        Thread {
            val session = buildVerifiedSession(oauthCode, cands, "", "douyin_one_key")
            mainHandler.post {
                val r = pendingDouyinResult
                pendingDouyinResult = null
                douyinFinishing = false
                runCatching { r?.success(session.toString()) }
            }
        }.start()
    }

    private fun cancelDouyinFlow(userCancelled: Boolean, timeout: Boolean = false, customError: String? = null, replyOld: Boolean = false) {
        douyinPollRunnable?.let { mainHandler.removeCallbacks(it) }
        douyinPollRunnable = null
        timeoutCheckRunnable?.let { mainHandler.removeCallbacks(it) }
        timeoutCheckRunnable = null
        awaitingReturnFromDouyin = false
        douyinFinishing = false
        val r = pendingDouyinResult
        pendingDouyinResult = null
        hideOverlay()
        if (r != null && (replyOld || userCancelled || timeout || customError != null)) {
            val err = customError
                ?: if (timeout) "抖音一键授权超时：未在时限内完成官方 OAuth 授权确认，本次未判定登录成功"
                else "已取消抖音一键登录，未判定登录成功"
            runCatching {
                r.success(JSONObject().put("ok", false).put("cancelled", userCancelled).put("error", err).toString())
            }
        }
    }

    fun cancelAll() {
        if (activeSmsResult != null || smsOpActive) {
            captchaPollRunnable?.let { mainHandler.removeCallbacks(it) }
            replySms(smsFail("已取消本次手机号验证"))
        }
        cancelDouyinFlow(userCancelled = true)
    }

    fun destroy() {
        cancelAll()
        runCatching {
            overlayRoot?.let { (it.parent as? ViewGroup)?.removeView(it) }
            webView?.removeAllViews()
            webView?.destroy()
        }
        webView = null
        overlayRoot = null
    }

    // ==================== Cookie / install_id / 会话验证 ====================

    fun isWebSession(cookie: String, userId: String): Boolean {
        val savedSid = prefs.getString("web_sessionid", "") ?: ""
        val savedCookie = prefs.getString("web_cookie", "") ?: ""
        val savedUid = prefs.getString("web_uid", "") ?: ""
        val c = cookie.trim()
        if (c.isEmpty()) return false
        if (savedSid.isNotEmpty() && c.contains("sessionid=$savedSid")) return true
        if (savedCookie.isNotEmpty() && c == savedCookie) return true
        if (savedUid.isNotEmpty() && userId.trim() == savedUid && savedCookie.isNotEmpty()) {
            // userId 与最近一次 Web 登录一致，且当前不是从官方 Root 重新提取的会话
            val rootSidInC = Regex("sessionid=([^;]+)").find(c)?.groupValues?.getOrNull(1)
            if (rootSidInC != null && rootSidInC == savedSid) return true
            if (prefs.getLong("web_saved_at", 0L) > System.currentTimeMillis() - 7 * 24 * 3600 * 1000L && savedCookie == c) return true
        }
        return false
    }

    fun ensureLunaInstallId(): String {
        val cached = prefs.getString("luna_install_id", "") ?: ""
        if (cached.length >= 12 && cached != "0") return cached
        val iid = registerLunaInstallId()
        if (iid.isNotEmpty()) prefs.edit().putString("luna_install_id", iid).apply()
        return iid
    }

    private fun registerLunaInstallId(): String {
        val cdid = UUID.randomUUID().toString()
        val openudid = String.format("%016x", java.util.Random().nextLong().and(Long.MAX_VALUE))
        val uu = UUID.randomUUID().toString().replace("-", "")
        val bodyJson = JSONObject()
            .put("magic_tag", "ss_app_log")
            .put("header", JSONObject()
                .put("aid", 8478)
                .put("app_name", "luna")
                .put("channel", "xiaomi_8478_64")
                .put("version_code", "10.2.19")
                .put("version_name", "10.2.19")
                .put("manifest_version_code", "100219")
                .put("update_version_code", 100219)
                .put("package", "com.luna.music")
                .put("device_platform", "android")
                .put("os", "Android")
                .put("os_api", "34")
                .put("os_version", "14")
                .put("device_model", "24031PN0DC")
                .put("device_brand", "Xiaomi")
                .put("device_manufacturer", "Xiaomi")
                .put("resolution", "1080*2400")
                .put("dpi", "440")
                .put("display_density", "xxhdpi")
                .put("language", "zh")
                .put("timezone", "Asia/Shanghai")
                .put("cdid", cdid)
                .put("openudid", openudid)
                .put("uuid", uu)
                .put("carrier", "CMCC")
                .put("ac", "wifi")
                .put("mcc_mnc", "46000")
            ).toString()
        return try {
            val conn = URL("https://log.snssdk.com/service/2/device_register/?aid=8478&device_platform=android&version_code=10.2.19&channel=xiaomi_8478_64").openConnection() as HttpURLConnection
            try {
                conn.requestMethod = "POST"
                conn.connectTimeout = 10000
                conn.readTimeout = 10000
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                conn.setRequestProperty("User-Agent", "com.luna.music/10.2.19 (Linux; U; Android 14) AppleWebKit/537.36")
                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { it.write(bodyJson) }
                val text = BufferedReader(InputStreamReader(conn.inputStream, Charsets.UTF_8)).use { it.readText() }
                val j = JSONObject(text)
                val iid = j.optString("install_id_str").ifEmpty { j.optString("install_id") }
                if (UID_RE.matches(iid)) iid else ""
            } finally {
                conn.disconnect()
            }
        } catch (_: Exception) {
            ""
        }
    }

    private fun collectWebCookies(): Map<String, String> {
        val map = LinkedHashMap<String, String>()
        val cm = CookieManager.getInstance()
        val urls = listOf(
            "https://open.douyin.com/",
            "https://www.douyin.com/",
            "https://beta-luna.douyin.com/",
            "https://music.douyin.com/"
        )
        for (u in urls) {
            val raw = cm.getCookie(u) ?: continue
            for (part in raw.split(";")) {
                val idx = part.indexOf('=')
                if (idx <= 0) continue
                val k = part.substring(0, idx).trim()
                val v = part.substring(idx + 1).trim()
                if (k.isNotEmpty() && !map.containsKey(k)) map[k] = v
            }
        }
        return map
    }

    private fun mapToCookieString(map: Map<String, String>): String =
        map.entries.joinToString("; ") { "${it.key}=${it.value}" }

    private fun lunaGet(pathAndQuery: String, cookie: String): JSONObject? {
        return try {
            val conn = URL("https://beta-luna.douyin.com$pathAndQuery").openConnection() as HttpURLConnection
            try {
                conn.requestMethod = "GET"
                conn.connectTimeout = 10000
                conn.readTimeout = 10000
                conn.setRequestProperty("Cookie", cookie)
                conn.setRequestProperty("x-luna-api-version", "2023-01-04")
                conn.setRequestProperty("x-luna-is-login", "1")
                conn.setRequestProperty("aid", "8478")
                conn.setRequestProperty("User-Agent", "com.luna.music/10.2.19 (Linux; U; Android 16; zh_CN) AppleWebKit/537.36")
                val code = conn.responseCode
                val stream = if (code in 200..299) conn.inputStream else conn.errorStream ?: return null
                val text = BufferedReader(InputStreamReader(stream, Charsets.UTF_8)).use { it.readText() }
                JSONObject(text)
            } finally {
                conn.disconnect()
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun httpGetText(urlStr: String, cookie: String): String {
        return try {
            val conn = URL(urlStr).openConnection() as HttpURLConnection
            try {
                conn.requestMethod = "GET"
                conn.connectTimeout = 10000
                conn.readTimeout = 10000
                conn.setRequestProperty("Cookie", cookie)
                conn.setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36")
                val code = conn.responseCode
                val s = if (code in 200..299) conn.inputStream else (conn.errorStream ?: return "")
                BufferedReader(InputStreamReader(s, Charsets.UTF_8)).use { it.readText() }
            } finally {
                conn.disconnect()
            }
        } catch (_: Exception) { "" }
    }

    private fun buildVerifiedSession(oauthCode: String, initialCands: List<String>, initialNick: String, modeLabel: String): JSONObject {
        val cookieMap = collectWebCookies().toMutableMap()
        val installId = ensureLunaInstallId()
        if (installId.isNotEmpty()) cookieMap["install_id"] = installId
        var cookieStr = mapToCookieString(cookieMap)

        // 从服务端 session cookie 绑定的身份接口解析当前真实登录用户 uid（CORS 无关的原生 GET）
        val verifiedCandidates = LinkedHashSet<String>()
        if (initialCands.isNotEmpty()) {
            // 先记录稍后交叉确认，优先以 session 资料接口返回为准
        }
        try {
            val selfTxt = httpGetText("https://www.douyin.com/aweme/v1/web/user/profile/self/?aid=1128", cookieStr)
            if (selfTxt.isNotEmpty()) {
                val sj = JSONObject(selfTxt)
                if (sj.optInt("status_code", -1) == 0) {
                    val u = sj.optJSONObject("user")
                    val suid = u?.optString("uid", "") ?: ""
                    if (UID_RE.matches(suid)) verifiedCandidates.add(suid)
                    val nick = u?.optString("nickname", "") ?: ""
                    if (initialNick.isEmpty() && nick.isNotEmpty()) initialNickHolder[0] = nick
                }
            }
        } catch (_: Exception) {}
        try {
            val aiTxt = httpGetText("https://www.douyin.com/passport/account/info/v2/?aid=1128", cookieStr)
            if (aiTxt.isNotEmpty()) {
                val aj = JSONObject(aiTxt)
                val d = aj.optJSONObject("data") ?: aj
                val uidNum = d.optLong("user_id", 0L)
                val suid = if (uidNum > 0L) uidNum.toString() else d.optString("user_id", "").trim()
                if (UID_RE.matches(suid)) verifiedCandidates.add(suid)
            }
        } catch (_: Exception) {}
        for (c in initialCands) if (UID_RE.matches(c)) verifiedCandidates.add(c)

        var finalUid = ""
        var finalNick = initialNick.ifEmpty { initialNickHolder[0] }

        for (cand in verifiedCandidates) {
            // 用 /luna/user/info 校验该 uid 是真实汽水用户并获取汽水侧昵称
            val info = lunaGet("/luna/user/info?user_id=$cand", cookieStr)
            val uObj = info?.optJSONObject("user")
            val lunaUid = uObj?.optString("id", "") ?: ""
            if (uObj != null && UID_RE.matches(lunaUid)) {
                finalUid = lunaUid
                val ln = uObj.optString("nickname", "").trim()
                if (ln.isNotEmpty()) finalNick = ln
                break
            }
            // 次校验：/luna/user/playlist 返回歌单结构
            val pl = lunaGet("/luna/user/playlist?user_id=$cand&cursor=0&count=20", cookieStr)
            if (pl != null && pl.has("playlists")) {
                finalUid = cand
                break
            }
        }

        if (finalUid.isEmpty()) {
            return errorJson("已完成官方授权票据校验，但未能解析并验证汽水账号 UID，本次未判定登录成功（请重试或使用 Root 一键导入）")
        }
        cookieStr = mapToCookieString(cookieMap)
        val sid = cookieMap["sessionid"] ?: ""

        prefs.edit()
            .putString("web_uid", finalUid)
            .putString("web_sessionid", sid)
            .putString("web_cookie", cookieStr)
            .putLong("web_saved_at", System.currentTimeMillis())
            .apply()

        val label = if (modeLabel == "douyin_one_key") "抖音一键登录官方 OAuth 授权" else "手机号短信验证码官方 OAuth 登录"
        return JSONObject()
            .put("ok", true)
            .put("cookie", cookieStr)
            .put("userid", finalUid)
            .put("nickname", finalNick)
            .put("token", sid.ifEmpty { oauthCode })
            .put("appid", "8478")
            .put("xt_token", "")
            .put("oauthCode", oauthCode)
            .put("mode", modeLabel)
            .put("message", "已通过$label 官方签名校验并换取真实授权凭证（code 已签发，UID $finalUid${if (finalNick.isNotEmpty()) " · $finalNick" else ""}），未拉起汽水音乐 App")
    }

    private val initialNickHolder = arrayOf("")
}
