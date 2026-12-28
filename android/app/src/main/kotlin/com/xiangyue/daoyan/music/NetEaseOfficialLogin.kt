package com.xiangyue.daoyan.music

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.util.Base64
import android.util.Log
import com.aegis.sdk.AegisNative
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.lang.reflect.InvocationHandler
import java.lang.reflect.Method
import java.lang.reflect.Proxy
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.KeyFactory
import java.security.SecureRandom
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPInputStream
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * 网易云平台手机号登录——纯自实现登录栈（第二种方案）。
 *
 * 全程只在《享乐》自身进程内运行：
 *  - URS 协议：纯 Kotlin SM4-CBC + RSA 信封，直连 sdk.reg.163.com（ini / sms send / login / check）。
 *  - 风控组件：WatchMan（libnetmobsec）与 Aegis（libAegisSDK）直接在本进程初始化与取 token / 生成 C= 密文。
 *  - xeapi 登录：自家 HttpURLConnection 直连 interface3.music.163.com，MUSIC_U 从本进程响应 Cookie 提取。
 *
 * 不调用 khookctl / khookd，不注入或读取官方网易云进程与 CookieStore，也不执行 su。
 * 仅 Root「一键获取认证」功能在 MainActivity 中原样独立保留。
 */
class NetEaseOfficialLogin(private val activity: Activity) {

    companion object {
        private const val TAG = "XYPureNE"
        private val ursSharedCookies = java.util.concurrent.ConcurrentHashMap<String, String>()

        // ---- URS 常量（源码与实测核对） ----
        private const val URS_HOST = "https://sdk.reg.163.com"
        private const val URS_PATH_INI = "/uns/sdk/app/v1/ini"
        private const val URS_PATH_SEND = "/uns/sdk/login/mob/sms/v1/send"
        private const val URS_PATH_LOGIN = "/uns/sdk/login/mob/sms/v1/login"
        private const val URS_PATH_CHECK = "/uns/sdk/login/mob/sms/v1/check"

        private const val URS_PUBKEY_B64 = "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCQYeknUCOXSFVS4JnIUVdWdxbZkT9tQtvEgAhqx0qnFpMrza/pAycovNplyqt3LS1o0crhThrdaWU8AFabsUkR/D60kUv6kapI81JSNa4NkHtqp3c9LMXvn0xZtiok9kMAOuBaCtXl/T4boXY4ulCFbMLc7b1cjpqiT/CKcSHA0wIDAQAB"
        private const val URS_PRIKEY_B64 = "MIICdgIBADANBgkqhkiG9w0BAQEFAASCAmAwggJcAgEAAoGBALn1Fjq5lZbfi7Fvs+JmaxU3RdrWOcC681lrA1UPz6ks4fJ/ngXShDIMnNP59eZVlEE1HxUnKHuCgn4nYzDBwm8aLezYY4XR3eGK699acO80nh/07hP/IK6OkrjW8sly7RxN4dYzv4Itvz01LzEfEjwXFVg6+p7i3SoZfH5eVruLAgMBAAECgYAaXwVuAo+SO9WFrj+mZbvd4F7JsAO0r05/acupLnrWlQTd7PcuADK7HkrHTPVwWsaRkMT9rPXyvglfdpp8eZ3nAXjiYGHXODkU/XDFslE3Fd2p9IcL2jQ3QzabPxsODtRUsHfR0+G+aZ35QUk7z1CYD/MIPgxnDpG3NhwwMCVIIQJBAO+3R00A4YklyThtsXBg1swftn2t2XA/Kf8zylq+5YrrNJOd5ytJbn9LT3sL/rbKtyHMCv9mO9AEDvH5sCDYV+MCQQDGlu7jd5Yt7/osivvc+0m9CQWHTzPbnlLUgvKDvdte4SPrD3sF8F31nhperQAKZWUaADFiA6MPhXyOmX6ETE45AkA4sdQ/NhIhabppiigJOB4VMPrsRo3Cqm24Wftl8vg/HtnUf+gIqNllad5mb7PSb6dYavW+6eMDk7IlMLSjUAeZAkBg4l/Xf484CBzQQFoR/FKEM/OLiNtu6LXWUbBJD4YHquUgF6RYSGU+oAyTZelgKQmC/tcYz1dtCh2zYDU2DBgZAkEAyNjYkQ2XXcJ3m0kfBWEf8GFJAYbOUhFOwCyQRAaE4q7gwroeujKhjvDEXuoMmzaPhZRRJ8SOWijSY0oObxsKGw=="
        private const val URS_PKG_SIGN = "ED88E97E0853246ECFB0EB6B513BA0C0"
        private const val URS_ACCESS_ID = "29c8a5f38b72a98ac74ac2c667d05dfa"
        private const val URS_UNIQUE_ID = "cdcbcfba76e1184317a020d8f31d82a05565ecf1"
        private const val URS_YD_UID = "fb163a65e6b720d4228888e5effb14bc19ac4219747e7bdaeb13cae82ecfc0ee4fcb718c492ed0f8bbe7ad8c84483c612b57b9d8045f074c6ac0569bd360dd4c"
        private const val URS_WEB_UA = "Mozilla/5.0 (Linux; Android 16; NX809J Build/BP2A.250605.031.A3; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/143.0.7499.192 Mobile Safari/537.36"

        // ---- xeapi / 设备 / Aegis 常量 ----
        private const val XEAPI_BASE = "https://interface3.music.163.com/xeapi/"
        private const val APP_VERSION = "9.6.48"
        private const val APP_UA = "NeteaseMusic/9.6.48.261218215731(9006048);Dalvik/2.1.0 (Linux; U; Android 16; NX809J Build/BP2A.250605.031.A3)"
        private const val X_MUSIC_A = "00E8AADAE3B4EF7056935E2CB88EFC19448C230D7A159B7BE7355207A26BDB44CFE0971CF7E091D2B9193115BA873B70F12035DA5A020ED497C0EA4EC682FFFD0A1E1BD2D432919C7D0C9442167A72F7548B3FACE7BF790251B3ED8421D87511771D538A12C20B638B97023BFA305FFB188EBD3CBAE14D141C18B335BD56B47993CFF6861C09A84670A78F6D47229DBC752D542B022254E595D87816C3F1094FC5075459E2F9E7D9C1911D7DBFD6CC51221C53A74319D21702E8F041442A1F70F2282D9E53CB4495C24817BD94F0BC2699B46FAB82E48D91A76CA1580CE0A49CD8F8A7F8E79FC30202C26D7E64E12AB76F58C7DD7067CC10D40FB912940B4F1CD66CA6F6B9F78F93417C9CAC47D03EF209BAFEE959823F3725C53D700AC06DB0516B9A7DE66521D6912E6357C149666C7264AEB507A7696C68190BE6AA67DE6AF8A569D5ADC1FEA724D71F5A538A6033A065F67B7F10F570DC8BF49067CE516CFF8B1845BF550413390C7836205B8E691072C19205594318A6212F60DB26E8CAF1BC500C28607148FF1E1D52ED0EA192C56EFC5D7FC82DA2D52028DD02DC93C8BB355BBEB49DE4F9C3BE55CADC9D9DD6B5A795E7BB1C392309366B5A29D94F1F6687F7FE35F32F43897B0965CA14CBAC94959271360CDFF42FB8C0CD760FF7A5F57EAC842E16776A6335472F183B2ECC1CB8B769E2E87A4E0A1ADD7BE6915564D9"
        private const val MCONFIG_INFO = "{\"IuRPVVmc3WWul9fT\":{\"version\":\"128290816\",\"appver\":\"9.6.48\"},\"tPJJnts2H31BZXmp\":{\"version\":\"5472256\",\"appver\":\"4.80.0\"},\"c0Ve6C0uNl2Am0Rl\":{\"version\":\"276480\",\"appver\":\"1.4.30\"},\"zr4bw6pKFDIZScpo\":{\"version\":\"3772416\",\"appver\":\"2.40.0\"}}"

        private const val AEGIS_S2 = "qx1aQw9rsEo/Aegd3XK9kW1c5ZEkisEocUgG1/j7G4Q="
        private const val AEGIS_S6 = "mUHCwVNWJbunMqAHf5MImuirT6plvs6VSFW62MGHstFQxhBGdEoIhLItH3djc4+FB/OKty3+lL2rGeoFBpVe5g=="

        private const val WATCHMAN_BIZ_ID = "YD00000558929251"
        private const val PREFS_NAME = "xy_ne_pure_login"

        private val loginLock = Any()
        private val random = SecureRandom()

        @Volatile private var watchmanInited: Boolean = false
        @Volatile private var cachedWatchmanToken: String = ""
        @Volatile private var cachedWatchmanTokenAt: Long = 0L
        @Volatile private var aegisInited: Boolean = false

    private class HttpResp(
        val code: Int,
        val body: String,
        val rawBytes: ByteArray,
        val setCookies: List<String>,
        val headers: Map<String, List<String>>
    )

    private fun headerValues(hm: Map<String, List<String>>, name: String): String? {
        for ((k, v) in hm) {
            if (k != null && k.equals(name, ignoreCase = true)) return v.firstOrNull()
        }
        return null
    }

    private fun rawHttp(
        method: String,
        url: String,
        body: ByteArray?,
        headers: Map<String, String>,
        timeoutMs: Int
    ): Pair<Int, String> {
        val r = rawHttpDetailed(method, url, body, headers, timeoutMs)
        return Pair(r.code, r.body)
    }

    private fun rawHttpDetailed(
        method: String,
        url: String,
        body: ByteArray?,
        headers: Map<String, String>,
        timeoutMs: Int
    ): HttpResp {
        var conn: HttpURLConnection? = null
        try {
            conn = URL(url).openConnection() as HttpURLConnection
            conn.requestMethod = method
            conn.connectTimeout = timeoutMs
            conn.readTimeout = timeoutMs
            conn.instanceFollowRedirects = true
            for ((k, v) in headers) {
                try { conn.setRequestProperty(k, v) } catch (_: Throwable) {}
            }
            // 禁用服务端 Brotli(br) 压缩响应，确保 JSON 明文可直接解析
            try { conn.setRequestProperty("Accept-Encoding", "identity") } catch (_: Throwable) {}
            if (body != null && method.uppercase() != "GET") {
                conn.doOutput = true
                conn.setFixedLengthStreamingMode(body.size)
                conn.outputStream.use { it.write(body); it.flush() }
            }
            val code = conn.responseCode
            val headersMap = conn.headerFields ?: emptyMap()
            val setCookies = ArrayList<String>()
            for ((hk, hv) in headersMap) {
                if (hk != null && hk.equals("Set-Cookie", ignoreCase = true) && hv != null) {
                    setCookies.addAll(hv)
                }
            }
            val stream: InputStream? = if (code in 200..399) conn.inputStream else (conn.errorStream ?: conn.inputStream)
            val raw = stream?.let { st ->
                try {
                    val input = if (conn.getHeaderField("Content-Encoding")?.equals("gzip", true) == true) GZIPInputStream(st) else st
                    input.use { it.readBytes() }
                } catch (_: Exception) { byteArrayOf() }
            } ?: byteArrayOf()
            return HttpResp(code, String(raw, Charsets.UTF_8), raw, setCookies, headersMap)
        } catch (e: Exception) {
            Log.w(TAG, "HTTP $method $url failed: ${e.message}")
            return HttpResp(-1, e.message ?: "network error", ByteArray(0), emptyList(), emptyMap())
        } finally {
            conn?.disconnect()
        }
    }

        // 本进程持久会话内共享的最近发码链上下文
        private var sharedChainId: String = ""
        private var sharedCheckToken: String = ""
        private var sharedDeviceId: String = ""
        private var sharedYdToken: String = ""
        private var sharedYdTokenAt: Long = 0L
        private var sharedPhone: String = ""
    }

    private val prefs: SharedPreferences =
        activity.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private data class LoginSession(
        val phone: String,
        var code: String = "",
        var ursToken: String = "",
        var checkToken: String = "",
        var chainId: String = "",
        var deviceId: String = "",
        var ydDeviceToken: String = "",
        var musicTu: String = "",
        var cmpageId: String = "page_register_login",
        var lastQuestionText: String = "",
        var questionScene: String = "",
        var uplinkPassed: Boolean = false,
        val cookies: LinkedHashMap<String, String> = LinkedHashMap()
    )

    @Volatile private var session: LoginSession? = null

    // ===========================================================================
    // Aegis 回调对象（公开方法 requireKey(int, String, long) 供 JNI 调用）
    // ===========================================================================
    class AegisKeyCallback(
        private val deviceIdProvider: () -> String,
        private val watchmanTokenProvider: () -> String
    ) {
        fun requireKey(type: Int, data: String, callbackHandle: Long) {
            if (type != 0) {
                try { AegisNative.onNetworkResponse(callbackHandle, -1, "") } catch (_: Throwable) {}
                return
            }
            Thread {
                try {
                    val obj = try { JSONObject(data) } catch (_: Exception) { JSONObject() }
                    obj.put("t1", watchmanTokenProvider())
                    obj.put("t2", "")
                    obj.put("os", "android")
                    obj.put("appVersion", APP_VERSION)
                    obj.put("deviceId", deviceIdProvider())
                    obj.put("uid", 0L)
                    // Aegis key 更新走 bsr/sk/get（普通 eapi 通道，H0(true) 表示不叠加 C=）
                    val form = "params=" + java.net.URLEncoder.encode(obj.toString(), "UTF-8")
                    val (code, body) = rawHttp(
                        "POST",
                        "https://interface3.music.163.com/eapi/bsr/sk/get",
                        form.toByteArray(Charsets.UTF_8),
                        mapOf(
                            "Content-Type" to "application/x-www-form-urlencoded",
                            "user-agent" to APP_UA
                        ),
                        15000
                    )
                    if (code in 200..299 && body.isNotEmpty()) {
                        AegisNative.onNetworkResponse(callbackHandle, 200, body)
                    } else {
                        AegisNative.onNetworkResponse(callbackHandle, -1, "")
                    }
                } catch (t: Throwable) {
                    Log.w(TAG, "Aegis requireKey failed: ${t.message}")
                    try { AegisNative.onNetworkResponse(callbackHandle, -1, "") } catch (_: Throwable) {}
                }
            }.start()
        }
    }

    // ===========================================================================
    // 公共入口（与 MainActivity MethodChannel 对齐）
    // ===========================================================================

    fun sendSms(mobile: String): String {
        val phone = mobile.trim()
        if (!Regex("^1\\d{10}$").matches(phone)) {
            return err("请输入正确的 11 位中国大陆手机号").toString()
        }
        synchronized(loginLock) {
            try {
                ensureSecurityEngines()

                // 若此前处于上行短信校验阶段（且手机号一致），用户发完短信重新点击「获取验证码」→ 先走 /check 验证上行
                val oldPending = pendingUpMsgFor(phone)
                if (oldPending.isNotEmpty()) {
                    val checkR = ursPost(URS_PATH_CHECK, JSONObject()
                        .put("username", phone)
                        .put("upMsg", oldPending)
                    )
                    val tok = checkR.data?.optString("token", "")?.takeIf { it.isNotEmpty() && it != "null" } ?: ""
                    if (checkR.result == "200" && tok.isNotEmpty()) {
                        val s = session?.takeIf { it.phone == phone } ?: buildFreshSession(phone)
                        s.ursToken = tok
                        s.uplinkPassed = true
                        session = s
                        rememberChain(s)
                        // 官方 UP_SMS_LOGIN (/sms/v1/check) 已直接签发 ursToken，不需要再要下行验证码，立即换登录凭证
                        val lp = doLoginCellphone(s)
                        val resStr = handleLoginResponse(s, lp).toString()
                        val rj = try { JSONObject(resStr) } catch (_: Exception) { null }
                        if (rj?.optBoolean("ok", false) == true || !rj?.optString("extraStep", "").isNullOrEmpty()) {
                            clearPendingUplink()
                        }
                        return resStr
                    }
                    val msg = checkR.msg.ifEmpty { "官方尚未确认收到上行短信" }
                    return err(
                        "等待官方收到上行短信…（$msg）",
                        JSONObject().put("needUplinkSms", true).put("pendingUplink", true)
                            .put("smsNumber", prefs.getString("up_num_$phone", "10690163331") ?: "10690163331")
                            .put("smsContent", prefs.getString("up_content_$phone", "手机登录") ?: "手机登录")
                    ).toString()
                }

                // 频控保护：普通下行码 55 秒内不重复发起 URS /send（防 406/411 触发率上升）
                val lastSend = prefs.getLong("last_send_ok_$phone", 0L)
                val gap = System.currentTimeMillis() - lastSend
                if (gap in 0 until 55_000L && session?.ursToken.isNullOrEmpty()) {
                    val leftSec = ((55_000L - gap) / 1000L + 1).toInt()
                    return err("为避免触发网易风控，请等待 ${leftSec} 秒后再重新获取验证码（若刚收到验证码可直接输入登录）。")
                        .put("cooldown", true).toString()
                }

                val s = buildFreshSession(phone)
                val shield0 = freshCheckToken("")
                if (shield0.isNotEmpty()) s.checkToken = shield0
                val yd0 = freshYdDeviceToken()
                if (yd0.isNotEmpty()) s.ydDeviceToken = yd0
                session = s

                // 1) xeapi cansend 轻预检（携带本进程 WatchMan checkToken 与 currentEnv）
                val preParams = baseLoginParams()
                    .put("cellphone", phone)
                    .put("ctCode", "86")
                    .put("businessChannel", "login")
                    .put("checkToken", s.checkToken)
                    .put("currentEnv", currentEnvJson(s.deviceId))
                val preR = xeapiPost("music/user/sms/captcha/cansend", preParams, s, "page_register_login", 25_000)
                val preCode = respCode(preR.json)
                Log.i(TAG, "cansend precheck http=${preR.httpCode} code=$preCode body=${preR.body.take(200)}")
                if (preR.httpCode in 200..299 && preR.json != null && preCode != -999) {
                    val canSend = preR.json.opt("canSend") != false
                    if (preCode != 200 || !canSend) {
                        val pm = respMsg(preR.json)
                        val msg = when (preCode) {
                            406, 8810 -> "当前网络环境触发网易发码风控（code=$preCode${if (pm.isNotEmpty()) "：$pm" else ""}），请切换网络或稍后再试。"
                            400 -> "手机号预检未通过（code=400${if (pm.isNotEmpty()) "：$pm" else ""}）"
                            else -> "发码预检未通过（code=$preCode${if (pm.isNotEmpty()) "：$pm" else ""}）"
                        }
                        return err(msg, JSONObject().put("code", preCode)).toString()
                    }
                }

                // 2) URS 纯协议 /send（username 放在 SM4 加密的 p1 内）
                val r = ursPost(URS_PATH_SEND, JSONObject().put("username", phone))
                if (r.result == "200") {
                    prefs.edit().putLong("last_send_ok_$phone", System.currentTimeMillis()).apply()
                    rememberChain(s)
                    return JSONObject()
                        .put("ok", true)
                        .put("stage", "sent")
                        .put("message", "验证码已发送，请查收短信（10 分钟内有效）")
                        .toString()
                }

                if (r.result == "12020" || r.codeFromData == 12020) {
                    val upCode = r.data?.optString("upCode", "").orEmpty().takeIf { it != "null" } ?: ""
                    val upMsg = r.data?.optString("upMessage", "").orEmpty().takeIf { it != "null" } ?: ""
                    val smsNumber = sequenceOf(upCode, upMessageSafe(upMsg))
                        .firstOrNull { it.matches(Regex("\\d{5,}")) } ?: "10690163331"
                    val smsContent = when {
                        upMsg.isNotEmpty() && upMsg != smsNumber -> upMsg
                        upCode.isNotEmpty() && upCode != smsNumber -> upCode
                        else -> "手机登录"
                    }
                    prefs.edit()
                        .putString("up_msg_$phone", upMsg.ifEmpty { "手机登录" })
                        .putString("up_num_$phone", smsNumber)
                        .putString("up_content_$phone", smsContent)
                        .apply()
                    return JSONObject()
                        .put("ok", false)
                        .put("code", 411)
                        .put("needUplinkSms", true)
                        .put("stage", "uplink_sms")
                        .put("smsNumber", smsNumber)
                        .put("smsContent", smsContent)
                        .put(
                            "message",
                            "网易安全校验要求上行短信验证：请用本手机号编辑「$smsContent」发送至 $smsNumber（普通短信资费）。发送后客户端会自动检测官方是否收到，确认后直接登录，无需再点「获取验证码」。"
                        )
                        .toString()
                }

                val uMsg = r.msg.ifEmpty { "请稍后重试" }
                val hint = when (r.result) {
                    "12010" -> "网易 URS 触发滑块验证（12010），建议稍后重试或在官方 App 登录一次降低风控。"
                    "12056" -> "网易 URS 触发安全计算验证（12056），请稍后降低频率再试。"
                    else -> "网易发码未通过 [URS ${r.result}]：$uMsg"
                }
                return err(hint, JSONObject().put("ursCode", r.result)).toString()
            } catch (t: Throwable) {
                Log.e(TAG, "sendSms exception", t)
                return err("发码请求异常：${t.message ?: t}").toString()
            }
        }
    }

    private fun upMessageSafe(s: String): String = s

    fun openUplink(smsNumber: String, smsContent: String): String {
        return try {
            val num = smsNumber.trim().ifEmpty { "10690163331" }
            val content = smsContent.ifEmpty { "手机登录" }
            val intent = Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:$num")).apply {
                putExtra("sms_body", content)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(intent)
            JSONObject().put("ok", true).put("message", "已打开短信应用，请确认收件人与内容后点击发送").toString()
        } catch (e: Exception) {
            err("无法打开系统短信应用：${e.message ?: e}，请手动编辑「$smsContent」发送至 $smsNumber").toString()
        }
    }

    fun login(mobile: String, code: String, extraStep: String = "", answer: String = ""): String {
        val phone = mobile.trim()
        val sms = code.trim()
        synchronized(loginLock) {
            if (extraStep == "cancel") {
                clearPendingUplink()
                session = null
                return JSONObject().put("ok", false).put("cancelled", true)
                    .put("message", "已取消本次登录").toString()
            }
            try {
                ensureSecurityEngines()

                if (extraStep.isEmpty()) {
                    if (!Regex("^1\\d{10}$").matches(phone)) {
                        return err("请输入正确的 11 位手机号").toString()
                    }
                    val old = session
                    val s: LoginSession = if (old != null && old.phone == phone) old else {
                        buildFreshSession(phone)
                    }
                    s.code = sms

                    // 分支 A：上行短信已通过 /check 拿到 ursToken（如上次仅 login/cellphone 瞬时失败，本轮直接重试换取登录态）
                    if (s.uplinkPassed && s.ursToken.isNotEmpty()) {
                        val lp = doLoginCellphone(s)
                        val resStr = handleLoginResponse(s, lp).toString()
                        val rj = try { JSONObject(resStr) } catch (_: Exception) { null }
                        if (rj?.optBoolean("ok", false) == true || !rj?.optString("extraStep", "").isNullOrEmpty()) {
                            clearPendingUplink()
                        }
                        return resStr
                    }

                    // 存在未完成上行验证且不填下行码：轮询 /check，官方确认收到短信后立即完成登录
                    if (sms.isEmpty() && pendingUpMsgFor(phone).isNotEmpty()) {
                        val upMsg = pendingUpMsgFor(phone)
                        val checkR = ursPost(URS_PATH_CHECK, JSONObject()
                            .put("username", phone)
                            .put("upMsg", upMsg)
                        )
                        val tok = checkR.data?.optString("token", "")?.takeIf { it.isNotEmpty() && it != "null" } ?: ""
                        Log.i(TAG, "uplink /check phone=$phone result=${checkR.result} msg=${checkR.msg} hasToken=${tok.isNotEmpty()}")
                        if (checkR.result == "200" && tok.isNotEmpty()) {
                            s.ursToken = tok
                            s.uplinkPassed = true
                            session = s
                            rememberChain(s)
                            val lp = doLoginCellphone(s)
                            val resStr = handleLoginResponse(s, lp).toString()
                            val rj = try { JSONObject(resStr) } catch (_: Exception) { null }
                            if (rj?.optBoolean("ok", false) == true || !rj?.optString("extraStep", "").isNullOrEmpty()) {
                                clearPendingUplink()
                            }
                            return resStr
                        }
                        val cmsg = checkR.msg.ifEmpty { "官方尚未确认收到" }
                        return err(
                            "等待官方收到上行短信…（URS ${checkR.result} $cmsg）",
                            JSONObject().put("needUplinkSms", true).put("pendingUplink", true)
                                .put("smsNumber", prefs.getString("up_num_$phone", "10690163331") ?: "10690163331")
                                .put("smsContent", prefs.getString("up_content_$phone", "手机登录") ?: "手机登录")
                        ).toString()
                    }

                    if (sms.length < 4) {
                        return err("请输入正确的手机号和短信验证码").toString()
                    }

                    // 分支 B：先 URS /sms/v1/login 校验短信码拿 ursToken，再走 xeapi login/cellphone
                    s.checkToken = freshCheckToken(s.checkToken)
                    val verify = ursPost(URS_PATH_LOGIN, JSONObject()
                        .put("username", phone)
                        .put("smsCode", sms)
                    )
                    if (verify.result == "200") {
                        val tok = verify.data?.optString("token", "").orEmpty()
                        if (tok.isNotEmpty() && tok != "null") s.ursToken = tok
                    } else {
                        val vmsg = verify.msg
                        Log.i(TAG, "URS sms login non-200: result=${verify.result} msg=$vmsg")
                        if (verify.result == "12020" || verify.codeFromData == 12020) {
                            val upMsg = verify.data?.optString("upMessage", "")?.takeIf { it.isNotEmpty() && it != "null" } ?: "手机登录"
                            val upNum = verify.data?.optString("upCode", "")?.takeIf { it.isNotEmpty() && it != "null" } ?: "10690163331"
                            prefs.edit()
                                .putString("up_msg_$phone", upMsg)
                                .putString("up_num_$phone", upNum)
                                .putString("up_content_$phone", upMsg)
                                .apply()
                            return err(
                                "网易安全校验要求上行短信验证：请用本手机号编辑「$upMsg」发送至 $upNum，发送后客户端会自动检测官方回执并直接登录，无需重新获取验证码。",
                                JSONObject().put("code", 411).put("needUplinkSms", true).put("stage", "uplink_sms")
                                    .put("smsNumber", upNum).put("smsContent", upMsg)
                            ).toString()
                        }
                        if (verify.result == "12056" || verify.result == "12010") {
                            return err("网易 URS 触发安全验证（${verify.result} ${vmsg.ifEmpty { "请稍后降低频率重试" }}），请稍后再试或在官方网易云 App 登录一次降低风控。").toString()
                        }
                        if (verify.result == "413" || verify.codeFromData == 413 || vmsg.contains("验证码错误")) {
                            return err("短信验证码校验未通过：请确认输入的是最近一条网易验证码（${vmsg.ifEmpty { "验证码错误" }}）").toString()
                        }
                    }
                    session = s
                    rememberChain(s)
                    val lp = doLoginCellphone(s)
                    return handleLoginResponse(s, lp).toString()
                } else {
                    val s = session
                    if (s == null || (s.phone != phone && phone.isNotEmpty())) {
                        return err("本次登录会话已失效或已结束，请重新点击「获取验证码」后再登录").toString()
                    }
                    s.checkToken = freshCheckToken(s.checkToken)
                    return when (extraStep) {
                        "phone_reuse" -> startPhoneReuse(s).toString()
                        "phone_reuse_confirm" -> {
                            val confirmParams = baseLoginParams()
                                .put("extJson", extJsonTemplate())
                                .put("manualUpgrade", "false")
                                .put("currentExploreHomeType", "main")
                                .put("_intercepted", "1")
                            val r = xeapiPost(
                                "login/cellphone/twice/used/confirm", confirmParams, s,
                                "page_second_account_choice", 40_000, extraMusicTuUuid = true
                            )
                            val rCode = respCode(r.json)
                            if (rCode == 200) {
                                s.cmpageId = "page_register_login"
                                handleLoginResponse(s, doLoginCellphone(s)).toString()
                            } else if (rCode == 8861) {
                                fetchAndReturnQuestion(s).toString()
                            } else {
                                val m = respMsg(r.json)
                                err("二次放号确认未通过（code=$rCode${if (m.isNotEmpty()) " $m" else ""}）").toString()
                            }
                        }
                        "question_verify" -> {
                            if (answer.trim().isEmpty()) {
                                return err("请输入密保问题答案").put("extraStep", "question")
                                    .put("questionText", s.lastQuestionText).toString()
                            }
                            val vParams = JSONObject()
                                .put("ans", answer.trim())
                                .put("scene", s.questionScene)
                                .put("useJskToken", "1")
                            val r = xeapiPost(
                                "login/cellphone/twice/question/verify", vParams, s,
                                "page_account_question_verify", 40_000
                            )
                            val rCode = respCode(r.json)
                            when (rCode) {
                                200 -> {
                                    s.cmpageId = "page_account_question_verify"
                                    handleLoginResponse(s, doLoginCellphone(s)).toString()
                                }
                                8830 -> startPhoneReuse(s).toString()
                                else -> {
                                    val m = respMsg(r.json)
                                    err(
                                        "密保答案验证未通过（code=$rCode${if (m.isNotEmpty()) " $m" else ""}），可直接修改答案后重试",
                                        JSONObject()
                                            .put("extraStep", "question")
                                            .put("questionText", s.lastQuestionText)
                                            .put("stepData", r.body)
                                    ).toString()
                                }
                            }
                        }
                        else -> err("未知的登录步骤：$extraStep").toString()
                    }
                }
            } catch (t: Throwable) {
                Log.e(TAG, "login exception", t)
                return err("登录请求异常：${t.message ?: t}").toString()
            }
        }
    }

    // ===========================================================================
    // 安全引擎初始化（WatchMan 反作弊 token + Aegis C= 引擎，均在本进程）
    // ===========================================================================

    private fun buildFreshSession(phone: String): LoginSession {
        val dev = getPersistentDeviceId()
        val tok = freshCheckToken("")
        return LoginSession(
            phone = phone,
            checkToken = tok,
            chainId = "v1_${dev}_android__${System.currentTimeMillis()}",
            deviceId = dev,
            ydDeviceToken = sharedYdToken
        )
    }

    private fun rememberChain(s: LoginSession) {
        sharedPhone = s.phone
        sharedChainId = s.chainId
        sharedCheckToken = s.checkToken
        sharedDeviceId = s.deviceId
        sharedYdToken = s.ydDeviceToken
    }

    private fun freshCheckToken(oldFallback: String): String {
        val now = System.currentTimeMillis()
        if (cachedWatchmanToken.isNotEmpty() && now - cachedWatchmanTokenAt < 90_000L) {
            return cachedWatchmanToken
        }
        val t = getWatchmanTokenBlocking(4000)
        if (t.isNotEmpty()) {
            cachedWatchmanToken = t
            cachedWatchmanTokenAt = now
            return t
        }
        return if (oldFallback.isNotEmpty()) oldFallback else cachedWatchmanToken
    }

    private fun getPersistentDeviceId(): String {
        var a = prefs.getString("dev_id_a", null)
        var b = prefs.getString("dev_id_b", null)
        if (a.isNullOrEmpty() || b.isNullOrEmpty()) {
            a = bytesToHex(randomBytes(8))
            b = bytesToHex(randomBytes(8))
            prefs.edit().putString("dev_id_a", a).putString("dev_id_b", b).apply()
        }
        val raw = "null\t02:00:00:00:00:00\t$a\t$b"
        val b64 = Base64.encodeToString(raw.toByteArray(Charsets.UTF_8), Base64.NO_WRAP)
        return URLEncoder.encode(b64, "UTF-8")
    }

    @Synchronized
    private fun ensureSecurityEngines() {
        // 1) 预加载 native 库（尽力加载，不因为单个失败中断其余引擎）
        try { System.loadLibrary("netmobsec-4.4.7") } catch (t: Throwable) { Log.w(TAG, "load netmobsec: ${t.message}") }
        try { System.loadLibrary("nesdk") } catch (t: Throwable) { Log.w(TAG, "load nesdk: ${t.message}") }

        // 2) 初始化 WatchMan（官方 mobsec 类在主 ClassLoader 中）
        if (!watchmanInited) {
            try {
                val cl = activity.classLoader
                val confCls = cl.loadClass("com.netease.mobsec.WatchManConf")
                val conf = confCls.getConstructor().newInstance()
                val netIf = cl.loadClass("com.netease.mobsec.AbstractNetClient")
                val netProxy = Proxy.newProxyInstance(cl, arrayOf(netIf), InvocationHandler { _, method, args ->
                    when (method.name) {
                        "toString" -> "XyWatchManNetClient"
                        "hashCode" -> System.identityHashCode(netIf)
                        "equals" -> false
                        "sendGet" -> {
                            val url = args?.getOrNull(0) as? String ?: ""
                            val timeout = (args?.getOrNull(1) as? Int) ?: 15000
                            try {
                                val (c, b) = rawHttp("GET", url, null, emptyMap(), timeout)
                                android.util.Pair.create(c, b)
                            } catch (e: Exception) {
                                android.util.Pair.create(-1, e.message ?: "")
                            }
                        }
                        "sendPost" -> {
                            val url = args?.getOrNull(0) as? String ?: ""
                            val body = args?.getOrNull(1) as? String ?: ""
                            val timeout = (args?.getOrNull(2) as? Int) ?: 15000
                            try {
                                val (c, b) = rawHttp("POST", url, body.toByteArray(Charsets.UTF_8), mapOf("Content-Type" to "application/json"), timeout)
                                android.util.Pair.create(c, b)
                            } catch (e: Exception) {
                                android.util.Pair.create(-1, e.message ?: "")
                            }
                        }
                        else -> android.util.Pair.create(-1, "unsupported")
                    }
                })
                try { confCls.getMethod("setAbstractNetClient", netIf).invoke(conf, netProxy) } catch (_: Throwable) {}
                try { confCls.getMethod("setCollectSensor", Boolean::class.javaPrimitiveType!!).invoke(conf, false) } catch (_: Throwable) {}
                try { confCls.getMethod("setCollectApk", Boolean::class.javaPrimitiveType!!).invoke(conf, false) } catch (_: Throwable) {}
                try { confCls.getMethod("setOnCoroutines", Boolean::class.javaPrimitiveType!!).invoke(conf, true) } catch (_: Throwable) {}

                val latch = CountDownLatch(1)
                val cbIf = cl.loadClass("com.netease.mobsec.InitCallback")
                val cbProxy = Proxy.newProxyInstance(cl, arrayOf(cbIf), InvocationHandler { _, method, _ ->
                    if (method.name == "onResult") latch.countDown()
                    null
                })
                val wmCls = cl.loadClass("com.netease.mobsec.WatchMan")
                val initM = wmCls.getMethod(
                    "init",
                    Context::class.java, String::class.java, confCls, cbIf
                )
                initM.invoke(null, activity.applicationContext, WATCHMAN_BIZ_ID, conf, cbProxy)
                latch.await(4, TimeUnit.SECONDS)
                watchmanInited = true
                Log.i(TAG, "WatchMan init invoked")
            } catch (t: Throwable) {
                Log.e(TAG, "WatchMan init error", t)
            }
        }

        // 3) 初始化 Aegis 加密引擎
        if (!aegisInited) {
            try {
                val pubFile = File(activity.filesDir, "aegissdk/public_key")
                if (!pubFile.exists() || pubFile.length() == 0L) {
                    pubFile.parentFile?.mkdirs()
                    activity.assets.open("aegis_public_key.bin").use { input ->
                        pubFile.outputStream().use { output -> input.copyTo(output) }
                    }
                }
                val dev = getPersistentDeviceId()
                val cbObj = AegisKeyCallback(
                    deviceIdProvider = { getPersistentDeviceId() },
                    watchmanTokenProvider = { cachedWatchmanToken }
                )
                val ret = AegisNative.initializeEngine(
                    pubFile.absolutePath, AEGIS_S2, dev, "android", APP_UA, AEGIS_S6, cbObj, 60
                )
                aegisInited = (ret == 0)
                Log.i(TAG, "Aegis initializeEngine ret=$ret")
            } catch (t: Throwable) {
                Log.e(TAG, "Aegis init error", t)
            }
        }
    }

    private fun getWatchmanTokenBlocking(timeoutMs: Long): String {
        if (!watchmanInited) return cachedWatchmanToken
        val cl = activity.classLoader
        val wmCls = cl.loadClass("com.netease.mobsec.WatchMan")
        // 官方 Security.getToken 走 2 参数异步 getToken(int, GetTokenCallback)，内部 p.a() 产出 232 位 hex 盾 token
        // （注意与同步 getToken(int) / getTokenAsync 内部 p.b() 产出的 168 字符普通 token 区分开）。
        try {
            val latch = CountDownLatch(1)
            var resultToken = ""
            var resultCode = -1
            val cbCls = cl.loadClass("com.netease.mobsec.GetTokenCallback")
            val cb = Proxy.newProxyInstance(cl, arrayOf(cbCls), InvocationHandler { _, m, args ->
                if (m.name == "onResult") {
                    resultCode = (args?.getOrNull(0) as? Int) ?: -1
                    resultToken = args?.getOrNull(2) as? String ?: ""
                    latch.countDown()
                }
                null
            })
            wmCls.getMethod("getToken", Int::class.javaPrimitiveType!!, cbCls)
                .invoke(null, 500, cb)
            latch.await(maxOf(timeoutMs, 6000L), TimeUnit.MILLISECONDS)
            Log.i(TAG, "WatchMan shield getToken(500,cb) code=$resultCode tokLen=${resultToken.length}")
            if (resultCode == 200 && resultToken.isNotEmpty()) return resultToken
        } catch (t: Throwable) {
            Log.w(TAG, "WatchMan shield getToken fallback: ${t.message}")
        }
        return try {
            val r = wmCls.getMethod("getToken", Int::class.javaPrimitiveType!!).invoke(null, timeoutMs.toInt())
            if (r != null) {
                val code = r.javaClass.getMethod("getCode").invoke(r) as? Int ?: -1
                val tok = r.javaClass.getMethod("getToken").invoke(r) as? String ?: ""
                if (code == 200) tok else ""
            } else ""
        } catch (_: Throwable) { "" }
    }

    private fun freshYdDeviceToken(): String {
        val now = System.currentTimeMillis()
        if (sharedYdToken.isNotEmpty() && now - sharedYdTokenAt < 300_000L) return sharedYdToken
        return try {
            val cl = activity.classLoader
            val ndCls = cl.loadClass("com.netease.mobsec.xs.NEDevice")
            val inst = ndCls.getMethod("get").invoke(null) ?: return ""
            val initCode = ndCls.getMethod("init", Context::class.java).invoke(inst, activity.applicationContext) as? Int ?: -1
            if (initCode != 200) {
                Log.w(TAG, "NEDevice init code=$initCode")
            }
            val res = ndCls.getMethod("getToken", String::class.java)
                .invoke(inst, "946be734f7a741f5b1f36970b3075c7f") ?: return ""
            val code = res.javaClass.getMethod("getCode").invoke(res) as? Int ?: -1
            val tok = res.javaClass.getMethod("getToken").invoke(res) as? String ?: ""
            Log.i(TAG, "NEDevice ydToken code=$code len=${tok.length}")
            if ((code == 200 || code == 201) && tok.isNotEmpty()) {
                sharedYdToken = tok
                sharedYdTokenAt = now
                tok
            } else ""
        } catch (t: Throwable) {
            Log.w(TAG, "NEDevice getToken error: ${t.message}")
            ""
        }
    }

    // ===========================================================================
    // URS 纯协议实现（SM4-CBC 加解密 p1/data + RSA 信封 p2/key/iv）
    // ===========================================================================

    private class UrsResp(
        val result: String,
        val msg: String,
        val data: JSONObject?,
        val outer: JSONObject
    ) {
        val codeFromData: Int
            get() = data?.optInt("code", -999) ?: -999
    }

    private fun ursPost(path: String, params: JSONObject?, allowReinit: Boolean = true): UrsResp {
        var appId = prefs.getString("urs_app_id", "") ?: ""
        if (appId.isEmpty() && path != URS_PATH_INI) {
            val initR = ursPost(URS_PATH_INI, null, false)
            appId = prefs.getString("urs_app_id", "") ?: ""
            Log.i(TAG, "URS auto init result=${initR.result} appIdLen=${appId.length}")
        }

        val keyHex = bytesToHex(randomBytes(16)) // 32 位小写 hex，解码 16 字节为 SM4 key
        val ivHex = bytesToHex(randomBytes(16))
        val p1 = JSONObject()
        if (appId.isNotEmpty()) p1.put("appId", appId)
        p1.put("product", "music")
            .put("platform", "android")
            .put("version", "1.6.12")
            .put("appVersion", APP_VERSION)
            .put("systemVersion", 36)
            .put("model", "NX809J")
            .put("resolution", "private")
            .put("carrier", "private")
            .put("network", "UNKNOWN")
            .put("emulator", 0)
            .put("aId", "private")
            .put("uniqueId", URS_UNIQUE_ID)
            .put("packageSign", URS_PKG_SIGN)
            .put("ydUniqueId", URS_YD_UID)
            .put("ua", URS_WEB_UA)
            .put("time", System.currentTimeMillis())
            .put("reqId", UUID.randomUUID().toString().replace("-", ""))
            .put("wmf", 0)

        if (params != null) {
            val keys = params.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                p1.put(k, params.get(k))
            }
        }

        val p1Cipher = Sm4.cbcEncryptPkcs7(
            p1.toString().toByteArray(Charsets.UTF_8),
            Sm4.hexToBytes(keyHex),
            Sm4.hexToBytes(ivHex)
        )
        val p1Hex = Sm4.bytesToHex(p1Cipher, false)

        val p2Plain = JSONObject().put("smkey", keyHex).put("smIv", ivHex).toString()
        val p2Rsa = rsaEncryptChunked(p2Plain.toByteArray(Charsets.UTF_8), URS_PUBKEY_B64, 117)
        val p2Hex = Sm4.bytesToHex(Base64.encodeToString(p2Rsa, Base64.NO_WRAP).toByteArray(Charsets.US_ASCII), true)

        val bodyJson = JSONObject().put("rtid", UUID.randomUUID().toString().replace("-", ""))
        if (path == URS_PATH_INI) bodyJson.put("sdv", JSONObject())
        if (appId.isNotEmpty()) bodyJson.put("utid", appId)

        val ursHeaders = LinkedHashMap<String, String>()
        ursHeaders["Content-Type"] = "application/json"
        ursHeaders["Connection"] = "close"
        ursHeaders["p1"] = p1Hex
        ursHeaders["p2"] = p2Hex
        ursHeaders["p3"] = URS_ACCESS_ID
        if (appId.isNotEmpty()) ursHeaders["Cookie"] = "URS_APPID=$appId"
        val ursHttp = rawHttpDetailed(
            "POST", URS_HOST + path, bodyJson.toString().toByteArray(Charsets.UTF_8),
            ursHeaders, 25_000
        )
        val httpCode = ursHttp.code
        val bodyText = ursHttp.body
        for (sc in ursHttp.setCookies) {
            val pairPart = sc.substringBefore(';').trim()
            val eq = pairPart.indexOf('=')
            if (eq > 0) {
                val ck = pairPart.substring(0, eq).trim()
                val cv = pairPart.substring(eq + 1).trim()
                if (ck.isNotEmpty() && cv.isNotEmpty() && !ck.startsWith("MUSIC_")) {
                    ursSharedCookies[ck] = cv
                }
            }
        }
        Log.i(TAG, "URS $path http=$httpCode len=${bodyText.length}")
        val outer = try { JSONObject(bodyText) } catch (_: Exception) { JSONObject() }
        var result = outer.optString("result", "")
        if (result.isEmpty() || result == "null") result = if (outer.optBoolean("success", false)) "200" else "-1"
        val outerMsg = outer.optString("msg", "")

        var dataJson: JSONObject? = null
        if (outer.optBoolean("enc", false) && outer.optString("data", "").isNotEmpty()) {
            try {
                val encData = outer.getString("data")
                val kB64 = outer.getString("key")
                val vB64 = outer.getString("iv")
                val rkStr = String(rsaDecryptChunked(Base64.decode(kB64, Base64.DEFAULT), URS_PRIKEY_B64, 128), Charsets.UTF_8).trim()
                val rvStr = String(rsaDecryptChunked(Base64.decode(vB64, Base64.DEFAULT), URS_PRIKEY_B64, 128), Charsets.UTF_8).trim()
                val plainBytes = Sm4.cbcDecryptPkcs7(Sm4.hexToBytes(encData), Sm4.hexToBytes(rkStr), Sm4.hexToBytes(rvStr))
                val plainStr = String(plainBytes, Charsets.UTF_8)
                Log.i(TAG, "URS $path decrypted data: ${plainStr.take(300)}")
                dataJson = JSONObject(plainStr)
            } catch (t: Throwable) {
                Log.e(TAG, "URS decrypt error for $path: ${t.message}")
            }
        } else if (outer.has("data") && outer.opt("data") is JSONObject) {
            dataJson = outer.optJSONObject("data")
        }

        if (result == "200" && path == URS_PATH_INI) {
            val newAppId = dataJson?.optString("appId", "")?.takeIf { it.isNotEmpty() && it != "null" } ?: ""
            if (newAppId.isNotEmpty()) {
                prefs.edit().putString("urs_app_id", newAppId).apply()
                ursSharedCookies["URS_APPID"] = newAppId
                Log.i(TAG, "Saved new URS appId length=${newAppId.length}")
            }
        }

        // 12025 会话/appId 失效 → 清缓存重跑 /ini 并重试一次
        if (result == "12025" && allowReinit && path != URS_PATH_INI) {
            prefs.edit().remove("urs_app_id").apply()
            ursPost(URS_PATH_INI, null, false)
            return ursPost(path, params, false)
        }

        val msg = outerMsg.ifEmpty {
            dataJson?.optString("msg", "")?.ifEmpty { dataJson.optString("message", "") } ?: ""
        }
        return UrsResp(result, msg, dataJson, outer)
    }

    private fun rsaEncryptChunked(plain: ByteArray, pubB64: String, chunkSize: Int): ByteArray {
        val spec = X509EncodedKeySpec(Base64.decode(pubB64, Base64.DEFAULT))
        val key = KeyFactory.getInstance("RSA").generatePublic(spec)
        val cipher = Cipher.getInstance("RSA/ECB/PKCS1Padding")
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val out = ByteArrayOutputStream()
        var off = 0
        while (off < plain.size) {
            val len = minOf(chunkSize, plain.size - off)
            out.write(cipher.doFinal(plain, off, len))
            off += len
        }
        return out.toByteArray()
    }

    private fun rsaDecryptChunked(cipherBytes: ByteArray, priB64: String, chunkSize: Int): ByteArray {
        val spec = PKCS8EncodedKeySpec(Base64.decode(priB64, Base64.DEFAULT))
        val key = KeyFactory.getInstance("RSA").generatePrivate(spec)
        val cipher = Cipher.getInstance("RSA/ECB/PKCS1Padding")
        cipher.init(Cipher.DECRYPT_MODE, key)
        val out = ByteArrayOutputStream()
        var off = 0
        while (off < cipherBytes.size) {
            val len = minOf(chunkSize, cipherBytes.size - off)
            out.write(cipher.doFinal(cipherBytes, off, len))
            off += len
        }
        return out.toByteArray()
    }

    // ===========================================================================
    // xeapi C= 加密请求与本进程响应解析
    // ===========================================================================

    private class XeResult(val httpCode: Int, val body: String, val json: JSONObject?, val setCookies: List<String>)

    private fun baseLoginParams(): JSONObject = JSONObject()
        .put("useJskToken", "1")
        .put("fromPage", "JSK")
        .put("rnBundleVersion", "0.0.48")
        .put("rnBundleName", "@music/kernel-service-login")
        .put("loginPageType", "anonymous")

    private fun currentEnvJson(deviceId: String): String = JSONObject()
        .put("deviceId", deviceId)
        .put("osType", "android")
        .put("appVersion", APP_VERSION)
        .toString()

    private fun extJsonTemplate(): String = JSONObject()
        .put("noteHomeType", "note")
        .put("homeFrameworkType", "fastPlay")
        .put("bottomTabList", "笔记,漫游,搜索")
        .put("selectedHomeTopTabCode", "fastPlay")
        .put("currentBottomTabCodes", "[\"main\",\"search\",\"social\",\"mine\"]")
        .put("adFreeExternalUserCheckParam", JSONObject().put("oaid", "").put("channel", "AndroidClientCheckParam").put("dpLink", ""))
        .put("shouldJumpToSearch", "0")
        .put("sharkBabyGroup", "c")
        .put("bottomTabDisplayStyle", 1)
        .toString()

    private fun formEncodeParams(params: JSONObject): String {
        val parts = ArrayList<String>()
        val it = params.keys()
        while (it.hasNext()) {
            val k = it.next()
            val v = params.opt(k)
            val vs = if (v == null || v == JSONObject.NULL) "" else v.toString()
            parts.add(Uri.encode(k) + "=" + Uri.encode(vs))
        }
        return parts.joinToString("&")
    }


    private fun xeapiPost(
        path: String,
        params: JSONObject,
        s: LoginSession,
        cmpageId: String,
        timeoutMs: Int = 40_000,
        extraMusicTuUuid: Boolean = false
    ): XeResult {
        val encoded = formEncodeParams(params)
        val urlStr = XEAPI_BASE + path + "?" + encoded
        val envelope = JSONObject()
            .put("contentType", "application/x-www-form-urlencoded;charset=utf-8")
            .put("method", "POST")
            .put("queryString", encoded + "&e_r=true")
            .put("content", encoded)

        val encBody: String = try {
            AegisNative.encrypt(envelope.toString()) ?: ""
        } catch (t: Throwable) {
            Log.e(TAG, "Aegis encrypt error: ${t.message}")
            ""
        }
        if (encBody.isEmpty() || !encBody.startsWith("C=")) {
            Log.e(TAG, "Aegis encrypt returned invalid body len=${encBody.length}")
            return XeResult(-1, "加密引擎未就绪（encrypt 返回无效）", null, emptyList())
        }

        val headers = LinkedHashMap<String, String>()
        if (s.checkToken.isNotEmpty()) headers["x-anticheattoken"] = s.checkToken
        headers["cm_no_encrypt_native_tag_20220105"] = "false"
        headers["user-agent"] = APP_UA
        headers["x-login-chain-id"] = s.chainId
        headers["x-client-enc-state"] = "ENCRYPTED"
        headers["x-music-a"] = X_MUSIC_A
        headers["x-deviceid"] = s.deviceId
        headers["x-sdeviceid"] = s.deviceId
        headers["x-os"] = "android"
        headers["x-osver"] = "16"
        headers["x-appver"] = APP_VERSION
        headers["x-buildver"] = "261218215731"
        headers["cmpageid"] = cmpageId
        headers["mconfig-info"] = MCONFIG_INFO
        headers["x-aeapi"] = "true"
        headers["x-mam-custommark"] = "cronet"
        if (extraMusicTuUuid) headers["x-music-tu"] = UUID.randomUUID().toString()
        else if (s.musicTu.isNotEmpty()) headers["x-music-tu"] = s.musicTu
        headers["cookie"] = buildCookieHeader(s)
        headers["Content-Type"] = "application/x-www-form-urlencoded;charset=utf-8"

        val rHttp = rawHttpDetailed("POST", urlStr, encBody.toByteArray(Charsets.UTF_8), headers, timeoutMs)
        val code = rHttp.code
        val body = decodeXeapiBody(rHttp)
        val setCookies = rHttp.setCookies
        for (sc in setCookies) {
            val pairPart = sc.substringBefore(';').trim()
            val eq = pairPart.indexOf('=')
            if (eq > 0) {
                val k = pairPart.substring(0, eq).trim()
                val v = pairPart.substring(eq + 1).trim()
                if (k.isNotEmpty() && v.isNotEmpty()) s.cookies[k] = v
            }
        }
        headerValues(rHttp.headers, "x-music-tu")?.let { if (it.isNotEmpty()) s.musicTu = it }
        if (s.cookies.containsKey("MUSIC_TU")) s.musicTu = s.cookies["MUSIC_TU"] ?: s.musicTu
        // 同步官方 x-encr-ssid / x-encr-sskey 会话参数给本进程 Aegis
        try {
            val ssid = headerValues(rHttp.headers, "x-encr-ssid")
            val sskey = headerValues(rHttp.headers, "x-encr-sskey")
            if (!ssid.isNullOrEmpty() && !sskey.isNullOrEmpty()) {
                AegisNative.setSession(ssid, sskey)
            }
        } catch (_: Throwable) {}
        val j = try { JSONObject(body) } catch (_: Exception) { null }
        val udSts = headerValues(rHttp.headers, "x-ud-sts") ?: ""
        Log.i(TAG, "xeapi $path http=$code udSts=$udSts resp=${body.take(260)}")
        return XeResult(code, body, j, setCookies)
    }

    /** xeapi 响应体为 AES-128-ECB/PKCS7 密文（与官方 libpoison deserialdata 一致），密钥 e82ckenh8dichen8。 */
    private fun decodeXeapiBody(rHttp: HttpResp): String {
        val raw = rHttp.rawBytes
        if (raw.isEmpty()) return rHttp.body
        if (rHttp.body.trimStart().startsWith("{") || rHttp.body.trimStart().startsWith("[")) return rHttp.body
        return try {
            val cipher = javax.crypto.Cipher.getInstance("AES/ECB/PKCS5Padding")
            cipher.init(
                javax.crypto.Cipher.DECRYPT_MODE,
                javax.crypto.spec.SecretKeySpec("e82ckenh8dichen8".toByteArray(Charsets.US_ASCII), "AES")
            )
            val plain = cipher.doFinal(raw)
            val unzipped = if (plain.size >= 2 && (plain[0].toInt() and 0xFF) == 0x1f && (plain[1].toInt() and 0xFF) == 0x8b) {
                java.util.zip.GZIPInputStream(plain.inputStream()).use { it.readBytes() }
            } else plain
            val text = String(unzipped, Charsets.UTF_8)
            Log.i(TAG, "xeapi decrypted len=${text.length} preview=${text.take(300)}")
            text
        } catch (t: Throwable) {
            Log.w(TAG, "xeapi decrypt failed: ${t.message}")
            rHttp.body
        }
    }

    private fun buildCookieHeader(s: LoginSession): String {
        val m = LinkedHashMap<String, String>()
        m["minors_mode_age_range"] = "0"
        for ((k, v) in ursSharedCookies) {
            if (!k.startsWith("MUSIC_")) m[k] = v
        }
        m.putAll(s.cookies)
        val ursAppId = prefs.getString("urs_app_id", "") ?: ""
        if (ursAppId.isNotEmpty()) m["URS_APPID"] = ursAppId
        if (s.musicTu.isNotEmpty()) m["MUSIC_TU"] = s.musicTu
        return m.entries.joinToString("; ") { "${it.key}=${it.value}" }
    }

    private fun doLoginCellphone(s: LoginSession): XeResult {
        val freshShield = getWatchmanTokenBlocking(8000)
        if (freshShield.isNotEmpty()) s.checkToken = freshShield
        // 官方原生短信登录链路：URS onePassLogin vd0.i.D("smsLogin", ursToken)
        // 请求参数仅 ursToken + nonce(UUID 带连字符) + checkToken；
        // 同时官方 T1() 与 cj2.a URSAppIdInterceptor 会在 Cookie 携带 URS_APPID=</ini appId>，
        // 服务端凭此 appId 向 URS 查证 ursToken 会话（缺少时会返回 -1 认证失败）。
        val ursAppId = prefs.getString("urs_app_id", "") ?: ""
        if (ursAppId.isNotEmpty()) {
            s.cookies["URS_APPID"] = ursAppId
            ursSharedCookies["URS_APPID"] = ursAppId
        }
        val primary = JSONObject()
            .put("ursToken", s.ursToken)
            .put("nonce", UUID.randomUUID().toString())
            .put("checkToken", s.checkToken)
        val r1 = xeapiPost("login/cellphone", primary, s, s.cmpageId, 40_000)
        Log.i(TAG, "login/cellphone onePassLogin result: ${r1.body.take(300)}")
        val c1 = respCode(r1.json ?: try { JSONObject(r1.body) } catch (_: Exception) { null })
        if (c1 == 200 || c1 == 8860 || c1 == 8861 || c1 == 8830 || c1 == 8831) return r1

        // 兜底：携带登录页基础参数再试一次（同样带 URS_APPID Cookie）
        val retryParams = baseLoginParams()
            .put("ursToken", s.ursToken)
            .put("nonce", UUID.randomUUID().toString())
            .put("checkToken", s.checkToken)
        if (s.ydDeviceToken.isNotEmpty()) retryParams.put("ydDeviceToken", s.ydDeviceToken)
        val r2 = xeapiPost("login/cellphone", retryParams, s, s.cmpageId, 40_000)
        Log.i(TAG, "login/cellphone baseParams fallback result: ${r2.body.take(300)}")
        val c2 = respCode(r2.json ?: try { JSONObject(r2.body) } catch (_: Exception) { null })
        if (c2 == 200 || c2 == 8860 || c2 == 8861 || c2 == 8830 || c2 == 8831) return r2
        return r1
    }

    private fun handleLoginResponse(s: LoginSession, r: XeResult): String {
        if (r.httpCode == -1 && r.json == null) {
            return err("官方登录请求失败：${r.body}").toString()
        }
        val bodyJson = r.json ?: try { JSONObject(r.body) } catch (_: Exception) { null }
        val code = respCode(bodyJson)
        val msg = respMsg(bodyJson)

        when (code) {
            200 -> {
                val musicU = extractMusicU(r, bodyJson)
                if (musicU.isEmpty()) {
                    return err("登录返回 200 但未提取到 MUSIC_U 凭证，请重试").toString()
                }
                val (uid, nick) = extractAccountInfo(bodyJson)
                val cookieMap = LinkedHashMap<String, String>()
                for (part in buildCookieHeader(s).split(';')) {
                    val idx = part.indexOf('=')
                    if (idx > 0) cookieMap[part.substring(0, idx).trim()] = part.substring(idx + 1).trim()
                }
                cookieMap["MUSIC_U"] = musicU
                if (s.musicTu.isNotEmpty()) cookieMap["MUSIC_TU"] = s.musicTu
                val cookieStr = cookieMap.entries.joinToString("; ") { "${it.key}=${it.value}" }
                clearPendingUplink()
                session = null
                return JSONObject()
                    .put("ok", true)
                    .put("cookie", cookieStr)
                    .put("MUSIC_U", musicU)
                    .put("userId", uid)
                    .put("token", musicU)
                    .put("nickname", nick)
                    .put("message", "登录成功，已通过纯自实现官方协议链路获取凭证")
                    .toString()
            }
            8860 -> return startPhoneReuse(s)
            8861 -> return fetchAndReturnQuestion(s)
            8830, 8831 -> {
                return err(
                    "网易触发账号安全二次验证（code=$code${if (msg.isNotEmpty()) "：$msg" else ""}）。\n" +
                        "建议先在本机官方网易云 App 内完成一次该账号的安全校验解禁，或改用「Root 一键获取」。",
                    JSONObject().put("extraStep", "risk_verify").put("stepData", r.body)
                ).toString().toString()
            }
            else -> {
                return when (code) {
                    502, 503, 504 -> err("网易云验证码校验未通过（code=$code）：验证码需为最近一次收到的短信且未过期")
                    413 -> err("短信验证码错误（code=413），请核对最新收到的验证码后重试")
                    410 -> err("该手机号尚未注册网易云账号（code=410），请先在官方网易云 App 完成注册")
                    406 -> err("操作过于频繁（code=406），请间隔几分钟后再试")
                    8810 -> err("网络环境存在安全风险（code=8810），建议切换 Wi-Fi/流量网络后稍候再试")
                    400 -> err("登录参数校验未通过（code=400${if (msg.isNotEmpty()) "：$msg" else ""}）")
                    else -> err("手机号登录失败（code=$code${if (msg.isNotEmpty()) "：$msg" else if (r.body.isNotEmpty()) " ${r.body.take(80)}" else ""}）")
                }.toString()
            }
        }
    }

    private fun extractMusicU(r: XeResult, bodyJson: JSONObject?): String {
        val direct = s_cookie(r.setCookies, "MUSIC_U")
        if (direct.isNotEmpty()) return direct
        val t = bodyJson?.optString("token", "")?.takeIf { it.isNotEmpty() && it != "null" }
        if (t != null) return t
        val inner = bodyJson?.optJSONObject("body")?.optString("token", "")?.takeIf { it.isNotEmpty() && it != "null" }
        return inner ?: ""
    }

    private fun s_cookie(lines: List<String>, name: String): String {
        val prefix = "$name="
        for (line in lines) {
            val first = line.substringBefore(';').trim()
            if (first.startsWith(prefix)) return first.substring(prefix.length).trim()
        }
        return ""
    }

    private fun extractAccountInfo(bodyJson: JSONObject?): Pair<String, String> {
        if (bodyJson == null) return Pair("", "")
        val profile = bodyJson.optJSONObject("profile") ?: bodyJson.optJSONObject("body")?.optJSONObject("profile")
        val account = bodyJson.optJSONObject("account") ?: bodyJson.optJSONObject("body")?.optJSONObject("account")
        val uid = (profile?.optString("userId", "")?.takeIf { it.isNotEmpty() && it != "null" }
            ?: account?.optString("id", "")?.takeIf { it.isNotEmpty() && it != "null" } ?: "")
        val nick = profile?.optString("nickname", "")?.takeIf { it != "null" } ?: ""
        return Pair(uid, nick)
    }

    private fun startPhoneReuse(s: LoginSession): String {
        val r = xeapiPost(
            "login/cellphone/twice/used/user/get",
            JSONObject().put("useJskToken", "1"), s, "page_second_account_choice", 40_000
        )
        return err(
            "官方检测到该手机号存在「二次放号」（号码回收后重新分配）。\n如果你本人是该号码的当前使用人，请点击下方「确认是新持有人并继续」。",
            JSONObject().put("extraStep", "phone_reuse").put("stepData", r.body)
        ).toString()
    }

    private fun fetchAndReturnQuestion(s: LoginSession): String {
        val params = baseLoginParams()
            .put("scene", s.questionScene)
            .put("checkToken", s.checkToken)
        val r = xeapiPost("login/cellphone/twice/question/get", params, s, "page_rn", 40_000)
        val bodyJson = r.json
        val code = respCode(bodyJson)
        if (code == 8830) return startPhoneReuse(s)

        if (code == 200) {
            val dataObj = bodyJson?.opt("data") ?: bodyJson?.optJSONObject("body")?.opt("data")
            if (!hasQuestionContent(bodyJson) && (dataObj == null || dataObj == JSONObject.NULL || dataObj.toString().isEmpty() || dataObj.toString() == "{}")) {
                s.cmpageId = "page_account_question_verify"
                return handleLoginResponse(s, doLoginCellphone(s))
            }
            val qText = extractQuestionText(bodyJson) ?: "请回答账号设置的密保问题"
            val sc = findStringByKeys(bodyJson, listOf("scene")) ?: s.questionScene
            s.lastQuestionText = qText
            s.questionScene = sc
            return err(
                "官方要求完成密保问题二次验证：",
                JSONObject().put("extraStep", "question").put("questionText", qText).put("stepData", r.body)
            ).toString()
        }
        val m = respMsg(bodyJson)
        return err("获取密保问题失败（code=$code${if (m.isNotEmpty()) "：$m" else ""}）").toString()
    }

    private fun hasQuestionContent(bodyJson: JSONObject?): Boolean {
        if (bodyJson == null) return false
        val found = findStringByKeys(bodyJson, listOf("question", "questionText", "questionTitle", "title"))
        if (!found.isNullOrBlank()) return true
        val d = bodyJson.opt("data") ?: bodyJson.optJSONObject("body")?.opt("data")
        return when (d) {
            is JSONArray -> d.length() > 0
            is JSONObject -> d.length() > 0
            is String -> d.trim().isNotEmpty()
            else -> false
        }
    }

    private fun findStringByKeys(obj: Any?, keys: List<String>): String? {
        if (obj == null || obj == JSONObject.NULL) return null
        if (obj is JSONObject) {
            for (k in keys) {
                val v = obj.optString(k, "")
                if (v.isNotEmpty() && v != "null" && !v.startsWith("http")) return v
            }
            val it = obj.keys()
            while (it.hasNext()) {
                val sub = findStringByKeys(obj.opt(it.next()), keys)
                if (!sub.isNullOrBlank()) return sub
            }
        } else if (obj is JSONArray) {
            for (i in 0 until obj.length()) {
                val sub = findStringByKeys(obj.opt(i), keys)
                if (!sub.isNullOrBlank()) return sub
            }
        }
        return null
    }

    private fun extractQuestionText(bodyJson: JSONObject?): String? {
        if (bodyJson == null) return null
        val primary = findStringByKeys(bodyJson, listOf("question", "questionText", "questionTitle"))
        if (!primary.isNullOrBlank()) return primary
        val title = findStringByKeys(bodyJson, listOf("title", "prompt", "desc", "tip"))
        if (!title.isNullOrBlank()) return title
        return null
    }

    // ===========================================================================
    // 通用小工具
    // ===========================================================================

    private fun innerBody(j: JSONObject?): JSONObject? = j?.optJSONObject("body") ?: j

    private fun respCode(j: JSONObject?): Int {
        if (j == null) return -999
        if (j.has("code")) return j.optInt("code", -999)
        val b = j.optJSONObject("body")
        if (b != null && b.has("code")) return b.optInt("code", -999)
        return -999
    }

    private fun respMsg(j: JSONObject?): String {
        if (j == null) return ""
        val rootMsg = j.optString("msg", "").ifEmpty { j.optString("message", "") }
        if (rootMsg.isNotEmpty() && rootMsg != "null") return rootMsg
        val b = j.optJSONObject("body")
        if (b != null) {
            val bm = b.optString("msg", "").ifEmpty { b.optString("message", "") }
            if (bm.isNotEmpty() && bm != "null") return bm
        }
        return ""
    }

    private fun err(message: String, extra: JSONObject? = null): JSONObject {
        val o = JSONObject().put("ok", false).put("message", message)
        if (extra != null) {
            val it = extra.keys()
            while (it.hasNext()) {
                val k = it.next()
                o.put(k, extra.get(k))
            }
        }
        return o
    }

    private fun pendingUpMsgFor(phone: String): String = prefs.getString("up_msg_$phone", "") ?: ""
    private fun clearPendingUplink() {
        val e = prefs.edit()
        val keys = prefs.all.keys.filter { it.startsWith("up_msg_") || it.startsWith("up_num_") || it.startsWith("up_content_") }
        for (k in keys) e.remove(k)
        e.apply()
    }

    private fun randomBytes(n: Int): ByteArray = ByteArray(n).also { random.nextBytes(it) }

    private fun bytesToHex(b: ByteArray): String = Sm4.bytesToHex(b, false)
}
