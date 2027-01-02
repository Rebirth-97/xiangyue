package com.xiangyue.daoyan.music

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.content.Intent
import android.net.Uri
import android.annotation.SuppressLint
import android.content.ComponentName
import android.content.ContentUris
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.database.sqlite.SQLiteDatabase
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Base64
import android.util.Size
import android.webkit.JavascriptInterface
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity() {

    private val channelName = "com.xiangyue.music/js_runtime"
    private val localMediaChannelName = "com.xiangyue.music/local_media"
    private val mediaNotificationChannelName = "com.xiangyue.music/media_notification"
    private val audioFxChannelName = "com.xiangyue.music/audio_fx"
    private val songRecognitionChannelName = "com.xiangyue.music/song_recognition"
    private val silenceTrimChannelName = "com.xiangyue.music/silence_trim"
    private val usbDacChannelName = "com.xiangyue.music/usb_dac"
    private val audioFxManager = AudioFxManager()
    private val nativeDspEngine = NativeDspEngine()
    private val silenceTrimEngine = SilenceTrimEngine()
    private val rootAudioTuner = RootAudioTuner()
    private val usbDacOutputManagerLazy = lazy { UsbDacOutputManager(applicationContext, mainHandler) }
    private val usbDacOutputManager: UsbDacOutputManager by usbDacOutputManagerLazy
    private lateinit var usbDacChannel: MethodChannel
    private val audioFxThread = android.os.HandlerThread("XiangYueAudioFxCtrl").apply { start() }
    private val audioFxHandler by lazy { Handler(audioFxThread.looper) }
    private val pendingApplyConfigSeq = java.util.concurrent.atomic.AtomicInteger(0)
    private val reqCodeAudioPerm = 20261
    private val reqCodeExportBackup = 20262
    private val reqCodeImportBackup = 20263
    private val reqCodeInitialPerms = 20264
    private val reqCodePlatformLogin = 20265
    private val reqCodeQqCaptcha = 20266
    private val reqCodeImportLocalJs = 20267
    private val reqCodePickVisualAsset = 20268
    private val reqCodePickAudioFxFile = 20269
    private val reqCodeExportAudioFxFile = 20270
    private val reqCodeMicPerm = 20271
    private val reqCodeMediaProjection = 20272
    private var pendingBackupExportContent: String? = null
    private var pendingBackupExportResult: MethodChannel.Result? = null
    private var pendingBackupImportResult: MethodChannel.Result? = null
    private var pendingPlatformLoginResult: MethodChannel.Result? = null
    private var pendingQqCaptchaResult: MethodChannel.Result? = null
    private var pendingLocalJsImportResult: MethodChannel.Result? = null
    private var pendingVisualAssetResult: MethodChannel.Result? = null
    private var pendingVisualAssetKind: String = "image"
    private var pendingAudioFxPickResult: MethodChannel.Result? = null
    private var pendingAudioFxExportResult: MethodChannel.Result? = null
    private var pendingAudioFxExportContent: String? = null
    private var pendingMicPermResult: MethodChannel.Result? = null
    private var pendingProjectionResult: MethodChannel.Result? = null
    private var pendingProjectionAutoStart: Boolean = false
    private var pendingProjectionShowFloating: Boolean = false
    private var pendingOverlayProjectionAfterMic: Boolean = false
    private lateinit var songRecognitionChannel: MethodChannel
    @Volatile
    private var qishuiLoginGeneration: Int = 0
    @Volatile
    private var pendingQishuiLoginActive: Boolean = false
    private val pendingInitialPermCallbacks = mutableListOf<(Boolean) -> Unit>()
    private lateinit var methodChannel: MethodChannel
    private lateinit var localMediaChannel: MethodChannel
    private lateinit var mediaNotificationChannel: MethodChannel
    private val mainHandler = Handler(Looper.getMainLooper())
    private var cachedNeOfficialBridge: NetEaseOfficialLogin? = null
    private fun neteaseOfficialBridge(): NetEaseOfficialLogin {
        cachedNeOfficialBridge?.let { return it }
        val b = NetEaseOfficialLogin(this)
        cachedNeOfficialBridge = b
        return b
    }
    private var jsWebView: WebView? = null
    private var webViewReady = false
    private val qishuiWebAuthManager: QishuiWebAuthManager by lazy {
        QishuiWebAuthManager(this, mainHandler)
    }
    private val pendingScripts = ConcurrentHashMap<String, String>()
    private val pendingHttpBodies = ConcurrentHashMap<String, String>()
    private val queuedWebViewActions = mutableListOf<Runnable>()
    private val pendingPermCallbacks = mutableListOf<(Boolean) -> Unit>()

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        super.onCreate(savedInstanceState)
        enableHighRefreshRate()
        // 注册享乐 Audio Engine V2.0 实时 C++20 PCM AudioProcessor（禁用系统 12 声道空间化劫持）
        com.ryanheise.just_audio.JustAudioPcmHook.setDisableSpatialization(true)
        com.ryanheise.just_audio.JustAudioPcmHook.setProcessorFactory {
            if (nativeDspEngine.isReady()) {
                XiangYueAudioProcessor(nativeDspEngine, silenceTrimEngine)
            } else {
                null
            }
        }
        usbDacOutputManager.init()
        handleOverlayProjectionIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleOverlayProjectionIntent(intent)
    }

    private fun handleOverlayProjectionIntent(intent: Intent?) {
        if (intent?.action != SongRecognitionService.ACTION_REQUEST_PROJECTION_FROM_OVERLAY) return
        intent.action = null
        val autoStart = intent.getBooleanExtra(SongRecognitionService.EXTRA_AUTO_START, true)
        val showFloating = intent.getBooleanExtra(SongRecognitionService.EXTRA_SHOW_FLOATING, true)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            pendingOverlayProjectionAfterMic = true
            pendingProjectionAutoStart = autoStart
            pendingProjectionShowFloating = showFloating
            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), reqCodeMicPerm)
            return
        }
        launchScreenCaptureForSongRec(autoStart = autoStart, showFloating = showFloating)
    }

    private fun launchScreenCaptureForSongRec(autoStart: Boolean, showFloating: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        pendingProjectionAutoStart = autoStart
        pendingProjectionShowFloating = showFloating
        try {
            val mpm = getSystemService(android.content.Context.MEDIA_PROJECTION_SERVICE) as android.media.projection.MediaProjectionManager
            startActivityForResult(mpm.createScreenCaptureIntent(), reqCodeMediaProjection)
        } catch (_: Throwable) {
            pendingProjectionResult?.success(false)
            pendingProjectionResult = null
        }
    }

    /**
     * 主动向系统申请同分辨率下的最高刷新率（如 120Hz），避免 HyperOS/MIUI 默认锁 60Hz 导致侧滑滚动发涩
     */
    private fun enableHighRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            val disp = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay
            } ?: return
            val currentMode = disp.mode
            val bestMode = disp.supportedModes
                .filter {
                    it.physicalWidth == currentMode.physicalWidth &&
                        it.physicalHeight == currentMode.physicalHeight
                }
                .maxByOrNull { it.refreshRate }
                ?: disp.supportedModes.maxByOrNull { it.refreshRate }
                ?: return
            val lp = window.attributes
            if (lp.preferredDisplayModeId != bestMode.modeId ||
                lp.preferredRefreshRate != bestMode.refreshRate
            ) {
                lp.preferredDisplayModeId = bestMode.modeId
                lp.preferredRefreshRate = bestMode.refreshRate
                window.attributes = lp
            }
        } catch (_: Throwable) {}
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, audioFxChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "attachSession" -> {
                        val sid = call.argument<Int>("sessionId") ?: 0
                        audioFxHandler.post {
                            val res = audioFxManager.attachSession(sid, applicationContext)
                            mainHandler.post { result.success(res) }
                        }
                    }
                    "applyConfig" -> {
                        val json = call.argument<String>("configJson") ?: "{}"
                        val seq = pendingApplyConfigSeq.incrementAndGet()
                        audioFxHandler.post {
                            if (seq != pendingApplyConfigSeq.get()) {
                                mainHandler.post {
                                    result.success(
                                        mapOf(
                                            "ok" to true,
                                            "coalesced" to true,
                                            "sessionAttached" to (audioFxManager.getCurrentSessionId() > 0),
                                            "engineReady" to true
                                        )
                                    )
                                }
                                return@post
                            }
                            val nativeUpdated = nativeDspEngine.updateConfigFromJson(json)
                            val res = if (nativeUpdated && nativeDspEngine.isPcmHooked()) {
                                // C++20 AudioProcessor 已实时接管 PCM 流：仅保留 Virtualizer/PresetReverb 空间辅助，硬旁路系统 DynamicsProcessing 避免双重 EQ
                                audioFxManager.applySpatialAuxOnly(json, applicationContext)
                                nativeDspEngine.buildEngineStatusMap(audioFxManager.getCurrentSessionId())
                            } else {
                                audioFxManager.applyConfig(json, applicationContext)
                            }
                            mainHandler.post { result.success(res) }
                        }
                    }
                    "release" -> {
                        audioFxHandler.post {
                            audioFxManager.release()
                            mainHandler.post { result.success(true) }
                        }
                    }
                    "getHardwareCapabilities" -> {
                        audioFxHandler.post {
                            val caps = audioFxManager.queryHardwareCapabilities(applicationContext).toMutableMap()
                            caps["nativeDspReady"] = nativeDspEngine.isReady()
                            caps["nativeIrLoaded"] = nativeDspEngine.isIrLoaded()
                            mainHandler.post { result.success(caps) }
                        }
                    }
                    "getNativeDspStatus" -> {
                        audioFxHandler.post {
                            val st = nativeDspEngine.getStatusMap()
                            mainHandler.post { result.success(st) }
                        }
                    }
                    "setNativeMetersEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        audioFxHandler.post {
                            nativeDspEngine.setMetersEnabled(enabled)
                            mainHandler.post { result.success(true) }
                        }
                    }
                    "loadNativeIrKernel" -> {
                        val path = call.argument<String>("path") ?: ""
                        val wetMix = (call.argument<Double>("wetMix") ?: 0.55).toFloat()
                        audioFxHandler.post {
                            val res = nativeDspEngine.loadImpulseResponseFile(path, wetMix)
                            mainHandler.post { result.success(res) }
                        }
                    }
                    "clearNativeIrKernel" -> {
                        audioFxHandler.post {
                            nativeDspEngine.clearImpulseResponse()
                            mainHandler.post { result.success(true) }
                        }
                    }
                    "probeRootAudioState" -> {
                        val sid = audioFxManager.getCurrentSessionId()
                        Thread {
                            val state = rootAudioTuner.probeState(applicationContext, sid)
                            mainHandler.post { result.success(state) }
                        }.start()
                    }
                    "executeRootAudioAction" -> {
                        val action = call.argument<String>("action") ?: ""
                        Thread {
                            val res = rootAudioTuner.executeAction(applicationContext, action)
                            mainHandler.post { result.success(res) }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
        songRecognitionChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, songRecognitionChannelName)
        SongRecognitionService.onEvent = { payload ->
            mainHandler.post {
                try { songRecognitionChannel.invokeMethod("onRecognitionEvent", payload) } catch (_: Throwable) {}
            }
        }
        SongRecognitionService.onPlayRecognizedSong = { payload ->
            mainHandler.post {
                try { songRecognitionChannel.invokeMethod("onRecognizedPlayAction", payload) } catch (_: Throwable) {}
            }
        }
        songRecognitionChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "checkPermissions" -> {
                    val hasMic = checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
                    val hasOverlay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        android.provider.Settings.canDrawOverlays(this)
                    } else true
                    result.success(
                        mapOf(
                            "hasRecordAudio" to hasMic,
                            "hasOverlay" to hasOverlay,
                            "hasMediaProjection" to SongRecognitionService.hasActiveProjection,
                            "supportsInternalCapture" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q),
                            "floatingVisible" to SongRecognitionService.isFloatingVisible,
                            "isRecognizing" to SongRecognitionService.isRecognizingNow,
                            "mode" to SongRecognitionService.currentMode
                        )
                    )
                }
                "requestMicPermission" -> {
                    if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                        result.success(true)
                    } else {
                        pendingMicPermResult?.success(false)
                        pendingMicPermResult = result
                        requestPermissions(arrayOf(android.Manifest.permission.RECORD_AUDIO), reqCodeMicPerm)
                    }
                }
                "requestOverlayPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !android.provider.Settings.canDrawOverlays(this)) {
                        try {
                            val intent = Intent(
                                android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                Uri.parse("package:$packageName")
                            )
                            startActivity(intent)
                        } catch (_: Throwable) {}
                        result.success(false)
                    } else {
                        result.success(true)
                    }
                }
                "requestInternalCapturePermission" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                        result.success(false)
                    } else {
                        pendingProjectionAutoStart = call.argument<Boolean>("autoStart") ?: false
                        pendingProjectionShowFloating = call.argument<Boolean>("showFloating") ?: false
                        pendingProjectionResult?.success(false)
                        pendingProjectionResult = result
                        try {
                            val mpm = getSystemService(android.content.Context.MEDIA_PROJECTION_SERVICE) as android.media.projection.MediaProjectionManager
                            startActivityForResult(mpm.createScreenCaptureIntent(), reqCodeMediaProjection)
                        } catch (_: Throwable) {
                            pendingProjectionResult = null
                            result.success(false)
                        }
                    }
                }
                "startRecognition" -> {
                    val mode = call.argument<String>("mode") ?: "mic"
                    val svcIntent = Intent(this, SongRecognitionService::class.java).apply {
                        action = SongRecognitionService.ACTION_START_RECOGNITION
                        putExtra(SongRecognitionService.EXTRA_MODE, mode)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(svcIntent)
                    } else {
                        startService(svcIntent)
                    }
                    result.success(true)
                }
                "stopRecognition" -> {
                    val svcIntent = Intent(this, SongRecognitionService::class.java).apply {
                        action = SongRecognitionService.ACTION_STOP_RECOGNITION
                    }
                    startService(svcIntent)
                    result.success(true)
                }
                "showFloatingRecognizer" -> {
                    val mode = call.argument<String>("mode") ?: "internal"
                    val svcIntent = Intent(this, SongRecognitionService::class.java).apply {
                        action = SongRecognitionService.ACTION_SHOW_FLOATING
                        putExtra(SongRecognitionService.EXTRA_MODE, mode)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(svcIntent)
                    } else {
                        startService(svcIntent)
                    }
                    result.success(true)
                }
                "hideFloatingRecognizer" -> {
                    val svcIntent = Intent(this, SongRecognitionService::class.java).apply {
                        action = SongRecognitionService.ACTION_HIDE_FLOATING
                    }
                    startService(svcIntent)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "loadScript" -> {
                    val scriptId = call.argument<String>("scriptId") ?: ""
                    val scriptName = call.argument<String>("scriptName") ?: "custom"
                    val rawScript = call.argument<String>("rawScript") ?: ""
                    pendingScripts[scriptId] = rawScript
                    ensureWebViewReady {
                        val safeId = JSONObject.quote(scriptId)
                        val safeName = JSONObject.quote(scriptName)
                        jsWebView?.evaluateJavascript("window.__xiangyueLoad($safeId, $safeName);", null)
                    }
                    result.success(true)
                }
                "resolveUrl" -> {
                    val reqId = call.argument<String>("reqId") ?: ""
                    val scriptId = call.argument<String>("scriptId") ?: ""
                    val payloadJson = call.argument<String>("payloadJson") ?: "{}"
                    pendingScripts["payload_$reqId"] = payloadJson
                    ensureWebViewReady {
                        val safeReq = JSONObject.quote(reqId)
                        val safeSid = JSONObject.quote(scriptId)
                        jsWebView?.evaluateJavascript("window.__xiangyueResolve($safeReq, $safeSid);", null)
                    }
                    result.success(true)
                }
                "httpResponse" -> {
                    val httpId = call.argument<String>("httpId") ?: ""
                    val respJson = call.argument<String>("respJson") ?: "{}"
                    pendingHttpBodies[httpId] = respJson
                    val safeHttpId = JSONObject.quote(httpId)
                    mainHandler.post {
                        jsWebView?.evaluateJavascript("window.__xiangyueHttpDone($safeHttpId);", null)
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, silenceTrimChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "configure" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val thresholdDb = call.argument<Int>("thresholdDb") ?: -45
                        silenceTrimEngine.configure(enabled, thresholdDb)
                        result.success(true)
                    }
                    "resetTrack" -> {
                        val token = call.argument<String>("trackToken") ?: ""
                        silenceTrimEngine.resetForTrack(token)
                        result.success(true)
                    }
                    "getRealtimeState" -> {
                        result.success(silenceTrimEngine.getRealtimeStateJson())
                    }
                    "scanFileSilence" -> {
                        val path = call.argument<String>("path") ?: ""
                        val thresholdDb = call.argument<Int>("thresholdDb") ?: -45
                        Thread {
                            val json = silenceTrimEngine.scanFileSilenceJson(path, thresholdDb)
                            mainHandler.post { result.success(json) }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }

        usbDacChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, usbDacChannelName)
        usbDacOutputManager.onStateChanged = { payload ->
            mainHandler.post {
                try { usbDacChannel.invokeMethod("onUsbDacStateChanged", payload) } catch (_: Throwable) {}
            }
        }
        usbDacOutputManager.init()
        usbDacChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getState" -> {
                    result.success(usbDacOutputManager.getState())
                }
                "rescan" -> {
                    result.success(usbDacOutputManager.rescan())
                }
                "configure" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    val bypassDsp = call.argument<Boolean>("bypassDsp") ?: true
                    val sampleRateMode = call.argument<String>("sampleRateMode") ?: "adaptive"
                    val preferredDeviceId = call.argument<String>("preferredDeviceId")
                    result.success(
                        usbDacOutputManager.configure(
                            enabled = enabled,
                            bypassDsp = bypassDsp,
                            sampleRateMode = sampleRateMode,
                            preferredDeviceId = preferredDeviceId
                        )
                    )
                }
                "selectDevice" -> {
                    val deviceId = call.argument<String>("deviceId")
                    result.success(usbDacOutputManager.selectDevice(deviceId))
                }
                "requestUsbPermission" -> {
                    val usbDeviceId = call.argument<Int>("usbDeviceId")
                    result.success(usbDacOutputManager.requestUsbPermission(usbDeviceId))
                }
                else -> result.notImplemented()
            }
        }

        localMediaChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, localMediaChannelName)
        localMediaChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestAudioPermission" -> {
                    ensureAudioPermission { granted ->
                        result.success(granted)
                    }
                }
                "requestInitialPermissions" -> {
                    requestInitialAppPermissions { audioGranted ->
                        result.success(
                            JSONObject()
                                .put("audioGranted", audioGranted)
                                .put("prompted", true)
                                .toString()
                        )
                    }
                }
                "scanLocalAudio" -> {
                    val path = call.argument<String>("path") ?: "/storage/emulated/0/Music"
                    val recursive = call.argument<Boolean>("recursive") ?: true
                    val ignoreShort = call.argument<Boolean>("ignoreShort") ?: true
                    ensureAudioPermission { granted ->
                        if (!granted) {
                            result.success(
                                JSONObject()
                                    .put("granted", false)
                                    .put("error", "未授予「音乐和音频」读取权限，请在系统弹窗或应用权限设置中开启")
                                    .put("tracks", JSONArray())
                                    .toString()
                            )
                        } else {
                            Thread {
                                val payload = scanLocalAudioInternal(path, recursive, ignoreShort)
                                mainHandler.post { result.success(payload) }
                            }.start()
                        }
                    }
                }
                "listLocalFolders" -> {
                    val path = call.argument<String>("path") ?: "/storage/emulated/0"
                    ensureAudioPermission { granted ->
                        Thread {
                            val payload = listLocalFoldersInternal(path, granted)
                            mainHandler.post { result.success(payload) }
                        }.start()
                    }
                }
                "exportBackupFile" -> {
                    val fileName = call.argument<String>("fileName") ?: "XiangYue_Backup.json"
                    val content = call.argument<String>("content") ?: ""
                    pendingBackupExportResult?.success(
                        JSONObject().put("ok", false).put("error", "已有正在进行的导出操作").toString()
                    )
                    pendingBackupExportContent = content
                    pendingBackupExportResult = result
                    try {
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "application/json"
                            putExtra(Intent.EXTRA_TITLE, fileName)
                        }
                        startActivityForResult(intent, reqCodeExportBackup)
                    } catch (e: Exception) {
                        pendingBackupExportResult = null
                        pendingBackupExportContent = null
                        result.success(JSONObject().put("ok", false).put("error", e.message ?: "无法打开系统文件保存器").toString())
                    }
                }
                "importBackupFile" -> {
                    pendingBackupImportResult?.success(
                        JSONObject().put("ok", false).put("error", "已有正在进行的导入操作").toString()
                    )
                    pendingBackupImportResult = result
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf("application/json", "text/plain", "application/octet-stream")
                            )
                        }
                        startActivityForResult(intent, reqCodeImportBackup)
                    } catch (e: Exception) {
                        pendingBackupImportResult = null
                        result.success(JSONObject().put("ok", false).put("error", e.message ?: "无法打开系统文件选择器").toString())
                    }
                }
                "pickLocalJsFile" -> {
                    pendingLocalJsImportResult?.success(
                        JSONObject().put("ok", false).put("error", "已有正在进行的本地音源选择操作").toString()
                    )
                    pendingLocalJsImportResult = result
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf(
                                    "application/javascript",
                                    "text/javascript",
                                    "application/x-javascript",
                                    "text/plain",
                                    "application/octet-stream"
                                )
                            )
                        }
                        startActivityForResult(intent, reqCodeImportLocalJs)
                    } catch (e: Exception) {
                        pendingLocalJsImportResult = null
                        result.success(
                            JSONObject().put("ok", false).put("error", e.message ?: "无法打开系统文件夹选择器").toString()
                        )
                    }
                }
                "moveTaskToBack" -> {
                    val moved = runCatching { moveTaskToBack(true) }.getOrDefault(false)
                    result.success(moved)
                }
                "setAppLauncherIcon" -> {
                    val presetId = call.argument<String>("presetId") ?: "default"
                    result.success(setAppLauncherIconInternal(presetId))
                }
                "pinCustomAppIconShortcut" -> {
                    val imagePath = call.argument<String>("imagePath") ?: ""
                    val label = call.argument<String>("label") ?: "享乐"
                    result.success(pinCustomAppIconShortcutInternal(imagePath, label))
                }
                "openAppPermissionSettings" -> {
                    result.success(openAppPermissionSettingsInternal())
                }
                "pickAudioFxFile" -> {
                    pendingAudioFxPickResult?.success(
                        JSONObject().put("ok", false).put("error", "已有正在进行的效果文件选择操作").toString()
                    )
                    pendingAudioFxPickResult = result
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        startActivityForResult(intent, reqCodePickAudioFxFile)
                    } catch (e: Exception) {
                        pendingAudioFxPickResult = null
                        result.success(
                            JSONObject().put("ok", false).put("error", e.message ?: "无法打开系统文件选择器").toString()
                        )
                    }
                }
                "exportAudioFxFile" -> {
                    val fileName = call.argument<String>("fileName") ?: "XiangYue_Preset.xyfx"
                    val content = call.argument<String>("content") ?: ""
                    pendingAudioFxExportResult?.success(
                        JSONObject().put("ok", false).put("error", "已有正在进行的效果文件导出操作").toString()
                    )
                    pendingAudioFxExportContent = content
                    pendingAudioFxExportResult = result
                    try {
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "application/octet-stream"
                            putExtra(Intent.EXTRA_TITLE, fileName)
                        }
                        startActivityForResult(intent, reqCodeExportAudioFxFile)
                    } catch (e: Exception) {
                        pendingAudioFxExportResult = null
                        pendingAudioFxExportContent = null
                        result.success(
                            JSONObject().put("ok", false).put("error", e.message ?: "无法打开系统文件保存器").toString()
                        )
                    }
                }
                "pickLocalVisualAsset" -> {
                    val kind = call.argument<String>("kind") ?: "image"
                    pendingVisualAssetResult?.success(
                        JSONObject().put("ok", false).put("error", "已有正在进行的文件选择操作").toString()
                    )
                    pendingVisualAssetResult = result
                    pendingVisualAssetKind = kind
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            if (kind == "font") {
                                type = "*/*"
                                putExtra(
                                    Intent.EXTRA_MIME_TYPES,
                                    arrayOf(
                                        "font/ttf",
                                        "font/otf",
                                        "font/collection",
                                        "application/x-font-ttf",
                                        "application/x-font-opentype",
                                        "application/font-sfnt",
                                        "application/octet-stream"
                                    )
                                )
                            } else {
                                type = "image/*"
                            }
                        }
                        startActivityForResult(intent, reqCodePickVisualAsset)
                    } catch (e: Exception) {
                        pendingVisualAssetResult = null
                        result.success(
                            JSONObject().put("ok", false).put("error", e.message ?: "无法打开系统文件选择器").toString()
                        )
                    }
                }
                "getDeviceDiagnostics" -> {
                    Thread {
                        val payload = collectDeviceDiagnosticsInternal()
                        mainHandler.post { result.success(payload) }
                    }.start()
                }
                "installApk" -> {
                    val filePath = call.argument<String>("filePath") ?: ""
                    result.success(installApkInternal(filePath))
                }
                "openExternalUrl" -> {
                    val url = call.argument<String>("url") ?: ""
                    result.success(openExternalUrlInternal(url))
                }
                "openPlatformWebLogin" -> {
                    val platformId = call.argument<String>("platformId") ?: ""
                    val platformName = call.argument<String>("platformName") ?: platformId
                    val loginUrl = call.argument<String>("loginUrl") ?: ""
                    val cookieDomains = call.argument<List<String>>("cookieDomains") ?: emptyList()
                    val useDesktopUa = call.argument<Boolean>("useDesktopUa") ?: false
                    pendingPlatformLoginResult?.success(
                        JSONObject().put("ok", false).put("error", "已有正在进行的登录窗口").toString()
                    )
                    pendingPlatformLoginResult = result
                    try {
                        val intent = Intent(this, PlatformLoginActivity::class.java).apply {
                            putExtra(PlatformLoginActivity.EXTRA_PLATFORM_ID, platformId)
                            putExtra(PlatformLoginActivity.EXTRA_PLATFORM_NAME, platformName)
                            putExtra(PlatformLoginActivity.EXTRA_LOGIN_URL, loginUrl)
                            putStringArrayListExtra(
                                PlatformLoginActivity.EXTRA_COOKIE_DOMAINS,
                                ArrayList(cookieDomains)
                            )
                            putExtra(PlatformLoginActivity.EXTRA_USE_DESKTOP_UA, useDesktopUa)
                        }
                        startActivityForResult(intent, reqCodePlatformLogin)
                    } catch (e: Exception) {
                        pendingPlatformLoginResult = null
                        result.success(
                            JSONObject().put("ok", false).put("error", e.message ?: "无法打开登录窗口").toString()
                        )
                    }
                }
                "openQqCaptcha" -> {
                    val url = call.argument<String>("url") ?: ""
                    if (url.isEmpty()) {
                        result.success(
                            JSONObject().put("ok", false).put("error", "验证地址为空").toString()
                        )
                    } else {
                        pendingQqCaptchaResult?.success(
                            JSONObject().put("ok", false).put("cancelled", true).toString()
                        )
                        pendingQqCaptchaResult = result
                        try {
                            val intent = Intent(this, QqCaptchaActivity::class.java).apply {
                                putExtra(QqCaptchaActivity.EXTRA_URL, url)
                            }
                            startActivityForResult(intent, reqCodeQqCaptcha)
                        } catch (e: Exception) {
                            pendingQqCaptchaResult = null
                            result.success(
                                JSONObject().put("ok", false)
                                    .put("error", e.message ?: "无法打开安全验证窗口").toString()
                            )
                        }
                    }
                }
                "clearPlatformCookies" -> {
                    try {
                        val cm = android.webkit.CookieManager.getInstance()
                        cm.removeAllCookies { cm.flush() }
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "saveImageToGallery" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val fileName = call.argument<String>("fileName") ?: "xiangyue_qr.png"
                    if (bytes == null || bytes.isEmpty()) {
                        result.success(JSONObject().put("ok", false).put("error", "图片数据为空").toString())
                    } else {
                        Thread {
                            val payload = saveImageToGalleryInternal(bytes, fileName)
                            mainHandler.post { result.success(payload) }
                        }.start()
                    }
                }
                "extractMobileAppAuthWithRoot" -> {
                    val platformId = call.argument<String>("platformId") ?: ""
                    val preferLite = call.argument<Boolean>("preferLite") ?: false
                    Thread {
                        val payload = extractMobileAppAuthWithRootInternal(platformId, preferLite)
                        mainHandler.post { result.success(payload) }
                    }.start()
                }
                "startQishuiOfficialLogin" -> {
                    // 抖音授权登录：直接在享乐内嵌官方 OAuth 页完成授权并复用 Cookie（不拉起抖音 App，也不拉起汽水音乐 App）
                    val mode = call.argument<String>("mode") ?: "douyin"
                    val timeoutSec = (call.argument<Int>("timeoutSeconds") ?: call.argument<Int>("timeoutSec") ?: 180).coerceIn(30, 300)
                    if (mode == "douyin") {
                        qishuiWebAuthManager.startDouyinLogin(timeoutSec, result)
                    } else {
                        result.success(JSONObject().put("ok", false).put("error", "请使用面板内手机号输入框与「获取验证码」按钮分步完成短信登录").toString())
                    }
                }
                "cancelQishuiOfficialLogin" -> {
                    qishuiLoginGeneration++
                    pendingQishuiLoginActive = false
                    qishuiWebAuthManager.cancelAll()
                    result.success(JSONObject().put("ok", true).toString())
                }
                "qishuiSendSmsCode" -> {
                    val phone = call.argument<String>("phone") ?: ""
                    qishuiWebAuthManager.sendSmsCode(phone, result)
                }
                "qishuiLoginWithSms" -> {
                    val phone = call.argument<String>("phone") ?: ""
                    val code = call.argument<String>("code") ?: ""
                    qishuiWebAuthManager.loginWithSms(phone, code, result)
                }
                "createQishuiPcQrCode" -> {
                    qishuiWebAuthManager.createPcQrCode(result)
                }
                "checkQishuiPcQrCode" -> {
                    val token = call.argument<String>("token") ?: ""
                    qishuiWebAuthManager.checkPcQrCode(token, result)
                }
                "isQishuiWebSession" -> {
                    val cookie = call.argument<String>("cookie") ?: ""
                    val userId = call.argument<String>("userId") ?: ""
                    result.success(qishuiWebAuthManager.isWebSession(cookie, userId))
                }
                "saveQishuiWebSession" -> {
                    val cookie = call.argument<String>("cookie") ?: ""
                    val userId = call.argument<String>("userId") ?: ""
                    val nickname = call.argument<String>("nickname") ?: ""
                    qishuiWebAuthManager.saveWebSession(cookie, userId, nickname)
                    result.success(JSONObject().put("ok", true).toString())
                }
                "getQishuiLunaInstallId" -> {
                    Thread {
                        val iid = qishuiWebAuthManager.ensureLunaInstallId()
                        mainHandler.post { result.success(iid) }
                    }.start()
                }
                "getQishuiLunaDeviceIds" -> {
                    Thread {
                        val iid = qishuiWebAuthManager.ensureLunaInstallId()
                        val did = qishuiWebAuthManager.ensureLunaDeviceId()
                        val out = JSONObject().put("installId", iid).put("deviceId", did).toString()
                        mainHandler.post { result.success(out) }
                    }.start()
                }
                "readQishuiLocalLibrary" -> {
                    Thread {
                        val payload = readQishuiLocalLibraryWithRoot()
                        mainHandler.post { result.success(payload) }
                    }.start()
                }
                // 官方 App 登录链路：URS SDK 发码/验码 + xeapi 加密登录（兼容上行短信风控与二次校验）
                "neteaseOfficialSendSms" -> {
                    val mobile = call.argument<String>("mobile") ?: ""
                    Thread {
                        val payload = neteaseOfficialBridge().sendSms(mobile)
                        mainHandler.post { result.success(payload) }
                    }.start()
                }
                "neteaseOfficialLogin" -> {
                    val mobile = call.argument<String>("mobile") ?: ""
                    val code = call.argument<String>("code") ?: ""
                    val extraStep = call.argument<String>("extraStep") ?: ""
                    val answer = call.argument<String>("answer") ?: ""
                    Thread {
                        val payload = neteaseOfficialBridge().login(mobile, code, extraStep, answer)
                        mainHandler.post { result.success(payload) }
                    }.start()
                }
                "neteaseOfficialOpenUplink" -> {
                    val smsNumber = call.argument<String>("smsNumber") ?: ""
                    val smsContent = call.argument<String>("smsContent") ?: ""
                    val payload = neteaseOfficialBridge().openUplink(smsNumber, smsContent)
                    result.success(payload)
                }
                else -> result.notImplemented()
            }
        }

        mediaNotificationChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            mediaNotificationChannelName
        )
        MediaPlaybackService.onMediaAction = { action, seekMs ->
            mainHandler.post {
                val args = mutableMapOf<String, Any>("action" to action)
                if (seekMs != null) {
                    args["positionMs"] = seekMs
                }
                mediaNotificationChannel.invokeMethod("onMediaAction", args)
            }
        }
        DesktopLyricsOverlayManager.onOverlayAction = { action, value ->
            mainHandler.post {
                val args = mutableMapOf<String, Any>("action" to action)
                if (value != null) {
                    args["value"] = value
                }
                mediaNotificationChannel.invokeMethod("onDesktopLyricsAction", args)
            }
        }
        mediaNotificationChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "checkOverlayPermission" -> {
                    result.success(DesktopLyricsOverlayManager.hasOverlayPermission(this))
                }
                "requestOverlayPermission" -> {
                    result.success(DesktopLyricsOverlayManager.requestOverlayPermission(this))
                }
                "updateDesktopLyricsConfig" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    val locked = call.argument<Boolean>("locked") ?: false
                    val fontSize = (call.argument<Number>("fontSize") ?: 18.0).toFloat()
                    val dualLine = call.argument<Boolean>("dualLine") ?: true
                    val style = call.argument<String>("style") ?: "mv_dual"
                    val lineCount = (call.argument<Number>("lineCount") ?: 2).toInt()
                    val widthPercent = (call.argument<Number>("widthPercent") ?: 0.92).toFloat()
                    val heightDp = (call.argument<Number>("heightDp") ?: 0.0).toFloat()
                    val highlightColor = ((call.argument<Number>("highlightColor")?.toLong() ?: 0xFF3BF58AL) and 0xFFFFFFFFL).toInt()
                    val normalColor = ((call.argument<Number>("normalColor")?.toLong() ?: 0xFFE8F4FFL) and 0xFFFFFFFFL).toInt()
                    val bgColor = ((call.argument<Number>("bgColor")?.toLong() ?: 0xFF102036L) and 0xFFFFFFFFL).toInt()
                    val bgOpacity = (call.argument<Number>("bgOpacity") ?: 0.78).toFloat()
                    val ok = DesktopLyricsOverlayManager.configure(
                        context = applicationContext,
                        enabled = enabled,
                        locked = locked,
                        fontSizeSp = fontSize,
                        dualLine = dualLine,
                        style = style,
                        lineCount = lineCount,
                        widthPercent = widthPercent,
                        heightDp = heightDp,
                        highlightColor = highlightColor,
                        normalColor = normalColor,
                        bgColor = bgColor,
                        bgOpacity = bgOpacity
                    )
                    result.success(ok)
                }
                "updateLyricBroadcast" -> {
                    val primary = call.argument<String>("primary") ?: ""
                    val secondary = call.argument<String>("secondary") ?: ""
                    val rawLines = call.argument<List<*>>("lines")
                    val lines = rawLines?.map { it?.toString() ?: "" } ?: emptyList()
                    val activeIndex = (call.argument<Number>("activeIndex") ?: 0).toInt()
                    val title = call.argument<String>("title") ?: ""
                    val artist = call.argument<String>("artist") ?: ""
                    val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                    val btEnabled = call.argument<Boolean>("bluetoothLyricsEnabled") ?: false
                    val desktopEnabled = call.argument<Boolean>("desktopLyricsEnabled") ?: false
                    if (desktopEnabled) {
                        DesktopLyricsOverlayManager.updateLyric(
                            context = applicationContext,
                            primary = primary,
                            secondary = secondary,
                            lines = lines,
                            activeIndex = activeIndex,
                            title = title,
                            artist = artist,
                            isPlaying = isPlaying
                        )
                    }
                    val intent = Intent(this, MediaPlaybackService::class.java).apply {
                        action = MediaPlaybackService.ACTION_UPDATE_LYRIC
                        putExtra(MediaPlaybackService.EXTRA_LYRIC_PRIMARY, primary)
                        putExtra(MediaPlaybackService.EXTRA_LYRIC_SECONDARY, secondary)
                        putExtra(MediaPlaybackService.EXTRA_TITLE, title)
                        putExtra(MediaPlaybackService.EXTRA_ARTIST, artist)
                        putExtra(MediaPlaybackService.EXTRA_IS_PLAYING, isPlaying)
                        putExtra(MediaPlaybackService.EXTRA_BLUETOOTH_LYRICS, btEnabled)
                        putExtra(MediaPlaybackService.EXTRA_DESKTOP_LYRICS, desktopEnabled)
                    }
                    try {
                        startService(intent)
                    } catch (_: Exception) {}
                    result.success(true)
                }
                "updatePlayback" -> {
                    val intent = Intent(this, MediaPlaybackService::class.java).apply {
                        action = MediaPlaybackService.ACTION_UPDATE
                        putExtra(MediaPlaybackService.EXTRA_SONG_ID, call.argument<String>("songId") ?: "")
                        putExtra(MediaPlaybackService.EXTRA_TITLE, call.argument<String>("title") ?: "享乐")
                        putExtra(MediaPlaybackService.EXTRA_ARTIST, call.argument<String>("artist") ?: "")
                        putExtra(MediaPlaybackService.EXTRA_COVER_URI, call.argument<String>("coverUri") ?: "")
                        putExtra(MediaPlaybackService.EXTRA_AUDIO_URI, call.argument<String>("audioUri") ?: "")
                        putExtra(MediaPlaybackService.EXTRA_IS_PLAYING, call.argument<Boolean>("isPlaying") ?: false)
                        putExtra(MediaPlaybackService.EXTRA_POSITION_MS, (call.argument<Number>("positionMs") ?: 0L).toLong())
                        putExtra(MediaPlaybackService.EXTRA_DURATION_MS, (call.argument<Number>("durationMs") ?: 0L).toLong())
                        putExtra(MediaPlaybackService.EXTRA_LOOP_MODE, call.argument<String>("loopMode") ?: "sequence")
                        putExtra(MediaPlaybackService.EXTRA_DESKTOP_LYRICS, call.argument<Boolean>("desktopLyricsEnabled") ?: false)
                    }
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            ContextCompat.startForegroundService(this, intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    } catch (_: Exception) {
                        try {
                            startService(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                }
                "clear" -> {
                    try {
                        val intent = Intent(this, MediaPlaybackService::class.java).apply {
                            action = MediaPlaybackService.ACTION_CLEAR
                        }
                        startService(intent)
                    } catch (_: Exception) {}
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun requiredAudioPermission(): String {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
    }

    private fun hasAudioPermission(): Boolean {
        return ContextCompat.checkSelfPermission(this, requiredAudioPermission()) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun allInitialRuntimePermissions(): List<String> {
        val perms = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            perms.add(Manifest.permission.READ_MEDIA_AUDIO)
            perms.add(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            perms.add(Manifest.permission.READ_EXTERNAL_STORAGE)
            if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.Q) {
                perms.add(Manifest.permission.WRITE_EXTERNAL_STORAGE)
            }
        }
        return perms
    }

    private fun requestInitialAppPermissions(onDone: (Boolean) -> Unit) {
        mainHandler.post {
            val missing = allInitialRuntimePermissions().filter {
                ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
            }
            if (missing.isEmpty()) {
                onDone(hasAudioPermission())
                return@post
            }
            val shouldLaunch = pendingInitialPermCallbacks.isEmpty()
            pendingInitialPermCallbacks.add(onDone)
            if (shouldLaunch) {
                ActivityCompat.requestPermissions(
                    this,
                    missing.toTypedArray(),
                    reqCodeInitialPerms
                )
            }
        }
    }

    private fun ensureAudioPermission(onResult: (Boolean) -> Unit) {
        mainHandler.post {
            if (hasAudioPermission()) {
                onResult(true)
                return@post
            }
            val shouldRequest = pendingPermCallbacks.isEmpty()
            pendingPermCallbacks.add(onResult)
            if (shouldRequest) {
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(requiredAudioPermission()),
                    reqCodeAudioPerm
                )
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == reqCodeMediaProjection) {
            val res = pendingProjectionResult
            val autoStart = pendingProjectionAutoStart
            val showFloating = pendingProjectionShowFloating
            pendingProjectionResult = null
            pendingProjectionAutoStart = false
            pendingProjectionShowFloating = false
            if (resultCode == Activity.RESULT_OK && data != null) {
                val svcIntent = Intent(this, SongRecognitionService::class.java).apply {
                    action = SongRecognitionService.ACTION_INIT_PROJECTION
                    putExtra(SongRecognitionService.EXTRA_RESULT_CODE, resultCode)
                    putExtra(SongRecognitionService.EXTRA_RESULT_DATA, data)
                    putExtra(SongRecognitionService.EXTRA_MODE, "internal")
                    putExtra(SongRecognitionService.EXTRA_AUTO_START, autoStart)
                    putExtra(SongRecognitionService.EXTRA_SHOW_FLOATING, showFloating)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(svcIntent)
                } else {
                    startService(svcIntent)
                }
                res?.success(true)
            } else {
                res?.success(false)
            }
            return
        }
        if (requestCode == reqCodeExportBackup) {
            val res = pendingBackupExportResult
            val body = pendingBackupExportContent ?: ""
            pendingBackupExportResult = null
            pendingBackupExportContent = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                Thread {
                    val payload = try {
                        val out = contentResolver.openOutputStream(uri, "wt") ?: contentResolver.openOutputStream(uri)
                        out?.use { it.write(body.toByteArray(Charsets.UTF_8)); it.flush() }
                        JSONObject().put("ok", true).put("uri", uri.toString()).toString()
                    } catch (e: Exception) {
                        JSONObject().put("ok", false).put("error", e.message ?: "写入失败").toString()
                    }
                    mainHandler.post { res?.success(payload) }
                }.start()
            } else {
                res?.success(JSONObject().put("ok", false).put("cancelled", true).toString())
            }
        } else if (requestCode == reqCodeImportBackup) {
            val res = pendingBackupImportResult
            pendingBackupImportResult = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                Thread {
                    val payload = try {
                        val text = contentResolver.openInputStream(uri)?.use {
                            it.bufferedReader(Charsets.UTF_8).readText()
                        } ?: ""
                        JSONObject().put("ok", true).put("content", text).toString()
                    } catch (e: Exception) {
                        JSONObject().put("ok", false).put("error", e.message ?: "读取失败").toString()
                    }
                    mainHandler.post { res?.success(payload) }
                }.start()
            } else {
                res?.success(JSONObject().put("ok", false).put("cancelled", true).toString())
            }
        } else if (requestCode == reqCodeImportLocalJs) {
            val res = pendingLocalJsImportResult
            pendingLocalJsImportResult = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                Thread {
                    val payload = try {
                        var displayName = "custom_source.js"
                        contentResolver.query(
                            uri,
                            arrayOf(android.provider.OpenableColumns.DISPLAY_NAME),
                            null,
                            null,
                            null
                        )?.use { cursor ->
                            if (cursor.moveToFirst()) {
                                val idx = cursor.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                                if (idx >= 0) {
                                    val n = cursor.getString(idx)?.trim()
                                    if (!n.isNullOrEmpty()) displayName = n
                                }
                            }
                        }
                        val text = contentResolver.openInputStream(uri)?.use {
                            it.bufferedReader(Charsets.UTF_8).readText()
                        } ?: ""
                        JSONObject()
                            .put("ok", true)
                            .put("fileName", displayName)
                            .put("uri", uri.toString())
                            .put("content", text)
                            .toString()
                    } catch (e: Exception) {
                        JSONObject().put("ok", false).put("error", e.message ?: "读取本地音源文件失败").toString()
                    }
                    mainHandler.post { res?.success(payload) }
                }.start()
            } else {
                res?.success(JSONObject().put("ok", false).put("cancelled", true).toString())
            }
        } else if (requestCode == reqCodePickVisualAsset) {
            val res = pendingVisualAssetResult
            val kind = pendingVisualAssetKind
            pendingVisualAssetResult = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                Thread {
                    val payload = try {
                        var displayName = if (kind == "font") "custom_font.ttf" else "custom_bg.jpg"
                        contentResolver.query(
                            uri,
                            arrayOf(android.provider.OpenableColumns.DISPLAY_NAME),
                            null,
                            null,
                            null
                        )?.use { cursor ->
                            if (cursor.moveToFirst()) {
                                val idx = cursor.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                                if (idx >= 0) {
                                    val n = cursor.getString(idx)?.trim()
                                    if (!n.isNullOrEmpty()) displayName = n
                                }
                            }
                        }
                        val subDirName = if (kind == "font") "custom_fonts" else "custom_backgrounds"
                        val outDir = File(filesDir, subDirName)
                        if (!outDir.exists()) outDir.mkdirs()
                        val dot = displayName.lastIndexOf('.')
                        val ext = if (dot > 0) displayName.substring(dot).lowercase() else (if (kind == "font") ".ttf" else ".jpg")
                        val safeBase = displayName
                            .replace(Regex("[^A-Za-z0-9\\u4e00-\\u9fa5_-]"), "_")
                            .take(36)
                            .ifEmpty { kind }
                        val outFile = File(outDir, "${safeBase}_${System.currentTimeMillis()}$ext")
                        contentResolver.openInputStream(uri)?.use { input ->
                            FileOutputStream(outFile).use { output ->
                                input.copyTo(output)
                            }
                        }
                        if (!outFile.exists() || outFile.length() < 32L) {
                            JSONObject().put("ok", false).put("error", "所选文件内容为空或无法读取").toString()
                        } else {
                            JSONObject()
                                .put("ok", true)
                                .put("fileName", displayName)
                                .put("savedPath", outFile.absolutePath.replace('\\', '/'))
                                .put("sizeBytes", outFile.length())
                                .toString()
                        }
                    } catch (e: Exception) {
                        JSONObject().put("ok", false).put("error", e.message ?: "导入文件失败").toString()
                    }
                    mainHandler.post { res?.success(payload) }
                }.start()
            } else {
                res?.success(JSONObject().put("ok", false).put("cancelled", true).toString())
            }
        } else if (requestCode == reqCodePickAudioFxFile) {
            val res = pendingAudioFxPickResult
            pendingAudioFxPickResult = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                Thread {
                    val payload = try {
                        var displayName = "effect_preset.txt"
                        contentResolver.query(
                            uri,
                            arrayOf(android.provider.OpenableColumns.DISPLAY_NAME),
                            null,
                            null,
                            null
                        )?.use { cursor ->
                            if (cursor.moveToFirst()) {
                                val idx = cursor.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                                if (idx >= 0) {
                                    val n = cursor.getString(idx)?.trim()
                                    if (!n.isNullOrEmpty()) displayName = n
                                }
                            }
                        }
                        val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: ByteArray(0)
                        if (bytes.isEmpty()) {
                            JSONObject().put("ok", false).put("error", "所选效果文件为空").toString()
                        } else if (bytes.size > 6 * 1024 * 1024) {
                            JSONObject().put("ok", false).put("error", "效果文件过大（上限 6MB）").toString()
                        } else {
                            val lower = displayName.lowercase()
                            val isBinary = lower.endsWith(".irs") || lower.endsWith(".wav")
                            var savedPath = ""
                            if (isBinary) {
                                val outDir = File(filesDir, "audio_fx_kernels")
                                if (!outDir.exists()) outDir.mkdirs()
                                val safeName = displayName.replace(Regex("[^A-Za-z0-9\\u4e00-\\u9fa5._-]"), "_").take(64)
                                val outFile = File(outDir, "${System.currentTimeMillis()}_$safeName")
                                outFile.writeBytes(bytes)
                                savedPath = outFile.absolutePath.replace('\\', '/')
                            }
                            val b64 = android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP)
                            JSONObject()
                                .put("ok", true)
                                .put("fileName", displayName)
                                .put("isBinary", isBinary)
                                .put("sizeBytes", bytes.size)
                                .put("savedPath", savedPath)
                                .put("base64", b64)
                                .toString()
                        }
                    } catch (e: Exception) {
                        JSONObject().put("ok", false).put("error", e.message ?: "读取效果文件失败").toString()
                    }
                    mainHandler.post { res?.success(payload) }
                }.start()
            } else {
                res?.success(JSONObject().put("ok", false).put("cancelled", true).toString())
            }
        } else if (requestCode == reqCodeExportAudioFxFile) {
            val res = pendingAudioFxExportResult
            val content = pendingAudioFxExportContent ?: ""
            pendingAudioFxExportResult = null
            pendingAudioFxExportContent = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                Thread {
                    val payload = try {
                        contentResolver.openOutputStream(uri)?.use { out ->
                            out.write(content.toByteArray(Charsets.UTF_8))
                            out.flush()
                        }
                        JSONObject().put("ok", true).put("uri", uri.toString()).toString()
                    } catch (e: Exception) {
                        JSONObject().put("ok", false).put("error", e.message ?: "导出效果文件失败").toString()
                    }
                    mainHandler.post { res?.success(payload) }
                }.start()
            } else {
                res?.success(JSONObject().put("ok", false).put("cancelled", true).toString())
            }
        } else if (requestCode == reqCodePlatformLogin) {
            val res = pendingPlatformLoginResult
            pendingPlatformLoginResult = null
            if (resultCode == Activity.RESULT_OK && data != null) {
                val cookie = data.getStringExtra(PlatformLoginActivity.RESULT_COOKIE) ?: ""
                val extraJson = data.getStringExtra(PlatformLoginActivity.RESULT_EXTRA_JSON) ?: "{}"
                val finalUrl = data.getStringExtra(PlatformLoginActivity.RESULT_FINAL_URL) ?: ""
                res?.success(
                    JSONObject()
                        .put("ok", true)
                        .put("cookie", cookie)
                        .put("extraJson", extraJson)
                        .put("finalUrl", finalUrl)
                        .toString()
                )
            } else {
                res?.success(JSONObject().put("ok", false).put("cancelled", true).toString())
            }
        } else if (requestCode == reqCodeQqCaptcha) {
            val res = pendingQqCaptchaResult
            pendingQqCaptchaResult = null
            if (resultCode == Activity.RESULT_OK) {
                val cookie = data?.getStringExtra(QqCaptchaActivity.RESULT_COOKIE) ?: ""
                res?.success(
                    JSONObject()
                        .put("ok", true)
                        .put("cookie", cookie)
                        .toString()
                )
            } else {
                res?.success(JSONObject().put("ok", false).put("cancelled", true).toString())
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqCodeAudioPerm) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            val cbs = pendingPermCallbacks.toList()
            pendingPermCallbacks.clear()
            for (cb in cbs) {
                cb(granted)
            }
        } else if (requestCode == reqCodeMicPerm) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            val res = pendingMicPermResult
            pendingMicPermResult = null
            res?.success(granted)
            if (pendingOverlayProjectionAfterMic) {
                pendingOverlayProjectionAfterMic = false
                if (granted) {
                    launchScreenCaptureForSongRec(
                        autoStart = pendingProjectionAutoStart,
                        showFloating = pendingProjectionShowFloating
                    )
                }
            }
        } else if (requestCode == reqCodeInitialPerms) {
            val audioOk = hasAudioPermission()
            val cbs = pendingInitialPermCallbacks.toList()
            pendingInitialPermCallbacks.clear()
            for (cb in cbs) {
                cb(audioOk)
            }
        }
    }

    private val supportedExts = setOf(
        "flac", "dsf", "dff", "wav", "m4a", "alac", "aiff", "aif",
        "ape", "wv", "mp3", "aac", "ogg", "opus"
    )

    private fun normalizeStoragePath(raw: String): String {
        var p = raw.trim().replace('\\', '/')
        if (p.startsWith("/sdcard")) {
            p = "/storage/emulated/0" + p.removePrefix("/sdcard")
        }
        while (p.length > 1 && p.endsWith("/")) {
            p = p.dropLast(1)
        }
        if (p.isEmpty()) p = "/storage/emulated/0/Music"
        // 若仍指向旧版默认的 Music/HiRes 且该子目录不存在，则自动回退到 /storage/emulated/0/Music
        if (p.equals("/storage/emulated/0/Music/HiRes", ignoreCase = true) && !File(p).exists()) {
            val fallback = "/storage/emulated/0/Music"
            if (File(fallback).exists()) p = fallback
        }
        return p
    }

    private fun isSupportedAudioFile(pathOrName: String): Boolean {
        val dot = pathOrName.lastIndexOf('.')
        if (dot <= 0 || dot >= pathOrName.length - 1) return false
        return supportedExts.contains(pathOrName.substring(dot + 1).lowercase())
    }

    private fun extractAndCacheCover(
        retriever: MediaMetadataRetriever,
        albumId: Long,
        keySeed: String
    ): String? {
        val coverDir = File(cacheDir, "covers")
        if (!coverDir.exists()) coverDir.mkdirs()
        val hashHex = keySeed.hashCode().toUInt().toString(16)
        val outFile = File(coverDir, "cov_$hashHex.jpg")
        if (outFile.exists() && outFile.length() > 512) {
            return outFile.absolutePath
        }
        try {
            val embedded = retriever.embeddedPicture
            if (embedded != null && embedded.size > 256) {
                FileOutputStream(outFile).use { it.write(embedded) }
                return outFile.absolutePath
            }
        } catch (_: Throwable) {}

        if (albumId > 0 && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                val albumUri = ContentUris.withAppendedId(
                    MediaStore.Audio.Albums.EXTERNAL_CONTENT_URI,
                    albumId
                )
                val bmp = contentResolver.loadThumbnail(albumUri, Size(512, 512), null)
                FileOutputStream(outFile).use {
                    bmp.compress(Bitmap.CompressFormat.JPEG, 88, it)
                }
                bmp.recycle()
                if (outFile.exists() && outFile.length() > 256) {
                    return outFile.absolutePath
                }
            } catch (_: Throwable) {}
        }
        return null
    }

    private fun scanLocalAudioInternal(
        rawPath: String,
        recursive: Boolean,
        ignoreShort: Boolean
    ): String {
        val targetPath = normalizeStoragePath(rawPath)
        val targetLower = targetPath.lowercase()
        val prefixLower = if (targetLower.endsWith("/")) targetLower else "$targetLower/"

        // 1. 若目标目录可见且有未入库音频，触发一次轻量 MediaScanner 索引
        try {
            val dir = File(targetPath)
            if (dir.exists() && dir.isDirectory) {
                val toIndex = mutableListOf<String>()
                val children = dir.listFiles()
                if (children != null) {
                    for (f in children) {
                        if (f.isFile && isSupportedAudioFile(f.name)) {
                            toIndex.add(f.absolutePath)
                            if (toIndex.size >= 30) break
                        }
                    }
                }
                if (toIndex.isNotEmpty()) {
                    val latch = CountDownLatch(toIndex.size)
                    MediaScannerConnection.scanFile(
                        applicationContext,
                        toIndex.toTypedArray(),
                        null
                    ) { _, _ -> latch.countDown() }
                    latch.await(700, TimeUnit.MILLISECONDS)
                }
            }
        } catch (_: Throwable) {}

        val tracks = JSONArray()
        val seenPaths = HashSet<String>()
        val maxTracks = 50000
        val deepProbeLimit = 600

        // 2. 通过 MediaStore.Audio.Media 查询全部音频（Android 11-16 商业级标准方案）
        val projection = mutableListOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.DATA,
            MediaStore.Audio.Media.DISPLAY_NAME,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.ALBUM_ID,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.MIME_TYPE
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            projection.add(MediaStore.Audio.Media.BITRATE)
        }

        try {
            contentResolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                projection.toTypedArray(),
                null,
                null,
                "${MediaStore.Audio.Media.DATE_ADDED} DESC"
            )?.use { cursor ->
                val idCol = cursor.getColumnIndex(MediaStore.Audio.Media._ID)
                val dataCol = cursor.getColumnIndex(MediaStore.Audio.Media.DATA)
                val nameCol = cursor.getColumnIndex(MediaStore.Audio.Media.DISPLAY_NAME)
                val titleCol = cursor.getColumnIndex(MediaStore.Audio.Media.TITLE)
                val artistCol = cursor.getColumnIndex(MediaStore.Audio.Media.ARTIST)
                val albumCol = cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM)
                val albumIdCol = cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM_ID)
                val durCol = cursor.getColumnIndex(MediaStore.Audio.Media.DURATION)
                val sizeCol = cursor.getColumnIndex(MediaStore.Audio.Media.SIZE)
                val bitrateCol = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    cursor.getColumnIndex(MediaStore.Audio.Media.BITRATE)
                } else -1

                while (cursor.moveToNext() && tracks.length() < maxTracks) {
                    val dataPath = if (dataCol >= 0) cursor.getString(dataCol) ?: "" else ""
                    if (dataPath.isEmpty()) continue
                    val normData = dataPath.replace('\\', '/')
                    val normLower = normData.lowercase()

                    if (targetLower != "/storage/emulated/0" && targetLower != "/") {
                        if (!normLower.startsWith(prefixLower) && normLower != targetLower) continue
                        if (!recursive) {
                            val rel = normLower.removePrefix(prefixLower)
                            if (rel.contains('/')) continue
                        }
                    }

                    if (!isSupportedAudioFile(normData)) continue
                    if (!seenPaths.add(normLower)) continue

                    val mediaId = if (idCol >= 0) cursor.getLong(idCol) else -1L
                    var durationMs = if (durCol >= 0) cursor.getLong(durCol) else 0L
                    if (ignoreShort && durationMs in 1..4999) continue

                    val contentUri = if (mediaId >= 0) {
                        ContentUris.withAppendedId(
                            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                            mediaId
                        )
                    } else null

                    val displayName = if (nameCol >= 0) cursor.getString(nameCol) ?: "" else ""
                    var title = if (titleCol >= 0) cursor.getString(titleCol) ?: "" else ""
                    var artist = if (artistCol >= 0) cursor.getString(artistCol) ?: "" else ""
                    val album = if (albumCol >= 0) cursor.getString(albumCol) ?: "" else ""
                    val albumId = if (albumIdCol >= 0) cursor.getLong(albumIdCol) else -1L
                    val sizeBytes = if (sizeCol >= 0) cursor.getLong(sizeCol) else 0L
                    var bitrate = if (bitrateCol >= 0) cursor.getInt(bitrateCol) else 0
                    var sampleRate = 0
                    var bitsPerSample = 0
                    var coverPath: String? = null

                    val needDeepProbe =
                        tracks.length() < deepProbeLimit ||
                            durationMs <= 0L ||
                            title.isBlank() ||
                            title.equals("<unknown>", true)
                    if (needDeepProbe) {
                        val retriever = MediaMetadataRetriever()
                        try {
                            if (contentUri != null) {
                                retriever.setDataSource(applicationContext, contentUri)
                            } else {
                                retriever.setDataSource(normData)
                            }
                            if (durationMs <= 0L) {
                                durationMs = retriever.extractMetadata(
                                    MediaMetadataRetriever.METADATA_KEY_DURATION
                                )?.toLongOrNull() ?: 0L
                            }
                            if (bitrate <= 0) {
                                bitrate = retriever.extractMetadata(
                                    MediaMetadataRetriever.METADATA_KEY_BITRATE
                                )?.toIntOrNull() ?: 0
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                sampleRate = retriever.extractMetadata(
                                    MediaMetadataRetriever.METADATA_KEY_SAMPLERATE
                                )?.toIntOrNull() ?: 0
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                bitsPerSample = retriever.extractMetadata(
                                    MediaMetadataRetriever.METADATA_KEY_BITS_PER_SAMPLE
                                )?.toIntOrNull() ?: 0
                            }
                            if (title.isBlank() || title.equals("<unknown>", true)) {
                                title = retriever.extractMetadata(
                                    MediaMetadataRetriever.METADATA_KEY_TITLE
                                ) ?: ""
                            }
                            if (artist.isBlank() || artist.equals("<unknown>", true)) {
                                artist = retriever.extractMetadata(
                                    MediaMetadataRetriever.METADATA_KEY_ARTIST
                                ) ?: ""
                            }
                            coverPath = extractAndCacheCover(retriever, albumId, normData)
                        } catch (_: Throwable) {
                        } finally {
                            try { retriever.release() } catch (_: Throwable) {}
                        }
                    }

                    val item = JSONObject()
                        .put("path", normData)
                        .put("contentUri", contentUri?.toString() ?: "")
                        .put("displayName", displayName)
                        .put("title", title)
                        .put("artist", artist)
                        .put("album", album)
                        .put("durationMs", durationMs)
                        .put("sizeBytes", sizeBytes)
                        .put("bitrate", bitrate)
                        .put("sampleRate", sampleRate)
                        .put("bitsPerSample", bitsPerSample)
                    if (!coverPath.isNullOrEmpty()) {
                        item.put("coverPath", coverPath)
                    }
                    tracks.put(item)
                }
            }
        } catch (_: Throwable) {}

        // 3. 补充扫描文件系统直读（覆盖刚拷入但尚未进入 MediaStore 的音频文件）
        try {
            val rootDir = File(targetPath)
            if (rootDir.exists() && rootDir.isDirectory) {
                val seq = if (recursive) rootDir.walkTopDown().maxDepth(5) else rootDir.walkTopDown().maxDepth(1)
                for (f in seq) {
                    if (tracks.length() >= maxTracks) break
                    if (!f.isFile || !isSupportedAudioFile(f.name)) continue
                    val normData = f.absolutePath.replace('\\', '/')
                    if (!seenPaths.add(normData.lowercase())) continue

                    var durationMs = 0L
                    var bitrate = 0
                    var sampleRate = 0
                    var bitsPerSample = 0
                    var title = ""
                    var artist = ""
                    var coverPath: String? = null
                    if (tracks.length() < deepProbeLimit) {
                        val retriever = MediaMetadataRetriever()
                        try {
                            retriever.setDataSource(normData)
                            durationMs = retriever.extractMetadata(
                                MediaMetadataRetriever.METADATA_KEY_DURATION
                            )?.toLongOrNull() ?: 0L
                            bitrate = retriever.extractMetadata(
                                MediaMetadataRetriever.METADATA_KEY_BITRATE
                            )?.toIntOrNull() ?: 0
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                sampleRate = retriever.extractMetadata(
                                    MediaMetadataRetriever.METADATA_KEY_SAMPLERATE
                                )?.toIntOrNull() ?: 0
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                bitsPerSample = retriever.extractMetadata(
                                    MediaMetadataRetriever.METADATA_KEY_BITS_PER_SAMPLE
                                )?.toIntOrNull() ?: 0
                            }
                            title = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE) ?: ""
                            artist = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST) ?: ""
                            coverPath = extractAndCacheCover(retriever, -1L, normData)
                        } catch (_: Throwable) {
                        } finally {
                            try { retriever.release() } catch (_: Throwable) {}
                        }
                    }
                    if (ignoreShort && durationMs in 1..4999) continue

                    val item = JSONObject()
                        .put("path", normData)
                        .put("contentUri", "")
                        .put("displayName", f.name)
                        .put("title", title)
                        .put("artist", artist)
                        .put("album", "")
                        .put("durationMs", durationMs)
                        .put("sizeBytes", f.length())
                        .put("bitrate", bitrate)
                        .put("sampleRate", sampleRate)
                        .put("bitsPerSample", bitsPerSample)
                    if (!coverPath.isNullOrEmpty()) {
                        item.put("coverPath", coverPath)
                    }
                    tracks.put(item)
                }
            }
        } catch (_: Throwable) {}

        return JSONObject()
            .put("granted", true)
            .put("resolvedPath", targetPath)
            .put("tracks", tracks)
            .toString()
    }

    private fun listLocalFoldersInternal(rawPath: String, granted: Boolean): String {
        val targetPath = normalizeStoragePath(rawPath)
        val prefix = if (targetPath.endsWith("/")) targetPath else "$targetPath/"
        val prefixLower = prefix.lowercase()
        val folderCounts = LinkedHashMap<String, Int>()
        var currentAudioCount = 0

        // 从 MediaStore 汇总每个子目录的真实音频数量
        if (granted) {
            try {
                contentResolver.query(
                    MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                    arrayOf(MediaStore.Audio.Media.DATA),
                    null,
                    null,
                    null
                )?.use { cursor ->
                    val dataCol = cursor.getColumnIndex(MediaStore.Audio.Media.DATA)
                    while (cursor.moveToNext()) {
                        val p = (cursor.getString(dataCol) ?: "").replace('\\', '/')
                        if (p.isEmpty() || !isSupportedAudioFile(p)) continue
                        val lower = p.lowercase()
                        if (!lower.startsWith(prefixLower)) continue
                        val rel = p.substring(prefix.length)
                        val slash = rel.indexOf('/')
                        if (slash < 0) {
                            currentAudioCount++
                        } else {
                            val subName = rel.substring(0, slash)
                            if (subName.isNotEmpty() && !subName.startsWith(".")) {
                                folderCounts[subName] = (folderCounts[subName] ?: 0) + 1
                            }
                        }
                    }
                }
            } catch (_: Throwable) {}
        }

        // 合并文件系统子目录列表
        try {
            val dir = File(targetPath)
            val entries = dir.listFiles()
            if (entries != null) {
                for (e in entries) {
                    if (e.isDirectory && !e.name.startsWith(".")) {
                        folderCounts.putIfAbsent(e.name, 0)
                    }
                }
            }
        } catch (_: Throwable) {}

        val arr = JSONArray()
        for (name in folderCounts.keys.sortedBy { it.lowercase() }) {
            arr.put(
                JSONObject()
                    .put("name", name)
                    .put("fullPath", "$prefix$name")
                    .put("audioFileCount", folderCounts[name] ?: 0)
            )
        }
        return JSONObject()
            .put("granted", granted)
            .put("currentPath", targetPath)
            .put("currentAudioCount", currentAudioCount)
            .put("folders", arr)
            .toString()
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun ensureWebViewReady(onReady: () -> Unit) {
        mainHandler.post {
            if (webViewReady && jsWebView != null) {
                onReady()
                return@post
            }
            queuedWebViewActions.add(Runnable { onReady() })
            if (jsWebView == null) {
                val wv = WebView(applicationContext)
                wv.settings.javaScriptEnabled = true
                wv.settings.domStorageEnabled = true
                wv.addJavascriptInterface(NativeJsBridge(), "XiangyueNative")
                wv.webViewClient = object : WebViewClient() {
                    override fun onPageFinished(view: WebView?, url: String?) {
                        webViewReady = true
                        val actions = queuedWebViewActions.toList()
                        queuedWebViewActions.clear()
                        for (act in actions) {
                            runCatching { act.run() }
                        }
                    }
                }
                jsWebView = wv
                wv.loadDataWithBaseURL("https://xiangyue.local/", bootstrapHtml(), "text/html", "UTF-8", null)
            }
        }
    }

    inner class NativeJsBridge {
        @JavascriptInterface
        fun getPendingScript(id: String): String {
            return pendingScripts[id] ?: ""
        }

        @JavascriptInterface
        fun takeHttpResponse(httpId: String): String {
            return pendingHttpBodies.remove(httpId) ?: "{}"
        }

        @JavascriptInterface
        fun postToDart(eventJson: String) {
            mainHandler.post {
                methodChannel.invokeMethod("onJsEvent", eventJson)
            }
        }
    }

    override fun onResume() {
        super.onResume()
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        enableHighRefreshRate()
        qishuiWebAuthManager.onHostResume()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        // 根界面侧滑/返回键仅将任务退回桌面后台继续播放音乐，绝不 finish() 销毁 FlutterEngine 导致音乐暂停
        if (moveTaskToBack(true)) {
            return
        }
        super.onBackPressed()
    }

    override fun onDestroy() {
        if (usbDacOutputManagerLazy.isInitialized()) {
            runCatching { usbDacOutputManager.release() }
        }
        runCatching { audioFxManager.release() }
        runCatching { qishuiWebAuthManager.destroy() }
        jsWebView?.destroy()
        jsWebView = null
        super.onDestroy()
    }

    private fun bootstrapHtml(): String = """
<!DOCTYPE html>
<html><head><meta charset="UTF-8"></head><body>
<script>
(function() {
  window.globalThis = window;
  var _httpSeq = 0;
  var _httpCbs = {};
  var _scripts = {};

  function _post(obj) {
    try { XiangyueNative.postToDart(JSON.stringify(obj)); } catch (e) {}
  }

  window.__xiangyueHttp = function(url, opts) {
    return new Promise(function(resolve, reject) {
      var id = 'h' + (++_httpSeq);
      _httpCbs[id] = { resolve: resolve, reject: reject };
      opts = opts || {};
      var body = null;
      if (opts.body !== undefined && opts.body !== null) {
        body = typeof opts.body === 'string' ? opts.body : JSON.stringify(opts.body);
      } else if (opts.data !== undefined && opts.data !== null) {
        body = typeof opts.data === 'string' ? opts.data : JSON.stringify(opts.data);
      } else if (opts.form && typeof opts.form === 'object') {
        var pairs = [];
        for (var k in opts.form) {
          if (Object.prototype.hasOwnProperty.call(opts.form, k)) {
            pairs.push(encodeURIComponent(k) + '=' + encodeURIComponent(String(opts.form[k])));
          }
        }
        body = pairs.join('&');
      }
      var headers = Object.assign({}, opts.headers || {});
      if (opts.form && !headers['Content-Type'] && !headers['content-type']) {
        headers['Content-Type'] = 'application/x-www-form-urlencoded';
      } else if ((opts.body && typeof opts.body === 'object') || (opts.data && typeof opts.data === 'object')) {
        if (!headers['Content-Type'] && !headers['content-type']) {
          headers['Content-Type'] = 'application/json';
        }
      }
      var finalUrl = url;
      if (opts.params && typeof opts.params === 'object') {
        var q = [];
        for (var pk in opts.params) {
          if (Object.prototype.hasOwnProperty.call(opts.params, pk)) {
            q.push(encodeURIComponent(pk) + '=' + encodeURIComponent(String(opts.params[pk])));
          }
        }
        if (q.length) finalUrl += (finalUrl.indexOf('?') >= 0 ? '&' : '?') + q.join('&');
      }
      _post({
        event: 'httpRequest',
        httpId: id,
        url: finalUrl,
        method: (opts.method || 'GET').toUpperCase(),
        headers: headers,
        body: body,
        timeoutMs: opts.timeout || 12000
      });
    });
  };

  window.__xiangyueHttpDone = function(httpId) {
    var cb = _httpCbs[httpId];
    delete _httpCbs[httpId];
    if (!cb) return;
    try {
      var raw = XiangyueNative.takeHttpResponse(httpId);
      var r = JSON.parse(raw);
      if (r.error) {
        cb.reject(new Error(r.error));
        return;
      }
      var parsed = r.body;
      try { parsed = JSON.parse(r.body); } catch (_) {}
      cb.resolve({ statusCode: r.statusCode || 200, status: r.statusCode || 200, headers: r.headers || {}, body: parsed, data: parsed, rawBody: r.body });
    } catch (e) {
      cb.reject(e);
    }
  };

  // 纯 JS MD5 实现（零外部依赖，兼容洛雪与 MusicFree 签名）
  function md5(str) {
    function cmn(q,a,b,x,s,t){a=add32(add32(a,q),add32(x,t));return add32((a<<s)|(a>>>(32-s)),b);}
    function ff(a,b,c,d,x,s,t){return cmn((b&c)|((~b)&d),a,b,x,s,t);}
    function gg(a,b,c,d,x,s,t){return cmn((b&d)|(c&(~d)),a,b,x,s,t);}
    function hh(a,b,c,d,x,s,t){return cmn(b^c^d,a,b,x,s,t);}
    function ii(a,b,c,d,x,s,t){return cmn(c^(b|(~d)),a,b,x,s,t);}
    function add32(a,b){return (a+b)&0xFFFFFFFF;}
    function md5blk(s){var b=[],i;for(i=0;i<64;i+=4){b[i>>2]=s.charCodeAt(i)+(s.charCodeAt(i+1)<<8)+(s.charCodeAt(i+2)<<16)+(s.charCodeAt(i+3)<<24);}return b;}
    function md5cycle(x,k){
      var a=x[0],b=x[1],c=x[2],d=x[3];
      a=ff(a,b,c,d,k[0],7,-680876936);d=ff(d,a,b,c,k[1],12,-389564586);c=ff(c,d,a,b,k[2],17,606105819);b=ff(b,c,d,a,k[3],22,-1044525330);
      a=ff(a,b,c,d,k[4],7,-176418897);d=ff(d,a,b,c,k[5],12,1200080426);c=ff(c,d,a,b,k[6],17,-1473231341);b=ff(b,c,d,a,k[7],22,-45705983);
      a=ff(a,b,c,d,k[8],7,1770035416);d=ff(d,a,b,c,k[9],12,-1958414417);c=ff(c,d,a,b,k[10],17,-42063);b=ff(b,c,d,a,k[11],22,-1990404162);
      a=ff(a,b,c,d,k[12],7,1804603682);d=ff(d,a,b,c,k[13],12,-40341101);c=ff(c,d,a,b,k[14],17,-1502002290);b=ff(b,c,d,a,k[15],22,1236535329);
      a=gg(a,b,c,d,k[1],5,-165796510);d=gg(d,a,b,c,k[6],9,-1069501632);c=gg(c,d,a,b,k[11],14,643717713);b=gg(b,c,d,a,k[0],20,-373897302);
      a=gg(a,b,c,d,k[5],5,-701558691);d=gg(d,a,b,c,k[10],9,38016083);c=gg(c,d,a,b,k[15],14,-660478335);b=gg(b,c,d,a,k[4],20,-405537848);
      a=gg(a,b,c,d,k[9],5,568446438);d=gg(d,a,b,c,k[14],9,-1019803690);c=gg(c,d,a,b,k[3],14,-187363961);b=gg(b,c,d,a,k[8],20,1163531501);
      a=gg(a,b,c,d,k[13],5,-1444681467);d=gg(d,a,b,c,k[2],9,-51403784);c=gg(c,d,a,b,k[7],14,1735328473);b=gg(b,c,d,a,k[12],20,-1926607734);
      a=hh(a,b,c,d,k[5],4,-378558);d=hh(d,a,b,c,k[8],11,-2022574463);c=hh(c,d,a,b,k[11],16,1839030562);b=hh(b,c,d,a,k[14],23,-35309556);
      a=hh(a,b,c,d,k[1],4,-1530992060);d=hh(d,a,b,c,k[4],11,1272893353);c=hh(c,d,a,b,k[7],16,-155497632);b=hh(b,c,d,a,k[10],23,-1094730640);
      a=hh(a,b,c,d,k[13],4,681279174);d=hh(d,a,b,c,k[0],11,-358537222);c=hh(c,d,a,b,k[3],16,-722521979);b=hh(b,c,d,a,k[6],23,76029189);
      a=hh(a,b,c,d,k[9],4,-640364487);d=hh(d,a,b,c,k[12],11,-421815835);c=hh(c,d,a,b,k[15],16,530742520);b=hh(b,c,d,a,k[2],23,-995338651);
      a=ii(a,b,c,d,k[0],6,-198630844);d=ii(d,a,b,c,k[7],10,1126891415);c=ii(c,d,a,b,k[14],15,-1416354905);b=ii(b,c,d,a,k[5],21,-57434055);
      a=ii(a,b,c,d,k[12],6,1700485571);d=ii(d,a,b,c,k[3],10,-1894986606);c=ii(c,d,a,b,k[10],15,-1051523);b=ii(b,c,d,a,k[1],21,-2054922799);
      a=ii(a,b,c,d,k[8],6,1873313359);d=ii(d,a,b,c,k[15],10,-30611744);c=ii(c,d,a,b,k[6],15,-1560198380);b=ii(b,c,d,a,k[13],21,1309151649);
      a=ii(a,b,c,d,k[4],6,-145523070);d=ii(d,a,b,c,k[11],10,-1120210379);c=ii(c,d,a,b,k[2],15,718787259);b=ii(b,c,d,a,k[9],21,-343485551);
      x[0]=add32(a,x[0]);x[1]=add32(b,x[1]);x[2]=add32(c,x[2]);x[3]=add32(d,x[3]);
    }
    var s = unescape(encodeURIComponent(String(str)));
    var n = s.length, state = [1732584193,-271733879,-1732584194,271733878], i;
    for (i=64;i<=n;i+=64) md5cycle(state, md5blk(s.substring(i-64,i)));
    s = s.substring(i-64);
    var tail = [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0];
    for (i=0;i<s.length;i++) tail[i>>2] |= s.charCodeAt(i) << ((i%4)<<3);
    tail[i>>2] |= 0x80 << ((i%4)<<3);
    if (i>55){md5cycle(state,tail);for(i=0;i<16;i++)tail[i]=0;}
    tail[14]=n*8;
    md5cycle(state,tail);
    var hex = '0123456789abcdef', out = '';
    for (i=0;i<4;i++) for (var j=0;j<4;j++) out += hex.charAt((state[i]>>(j*8+4))&15) + hex.charAt((state[i]>>(j*8))&15);
    return out;
  }

  function makeAxios() {
    var fn = function(cfg) {
      if (typeof cfg === 'string') return window.__xiangyueHttp(cfg, { method: 'GET' });
      return window.__xiangyueHttp(cfg.url, cfg);
    };
    fn.get = function(url, cfg) { return window.__xiangyueHttp(url, Object.assign({}, cfg, { method: 'GET' })); };
    fn.post = function(url, data, cfg) { return window.__xiangyueHttp(url, Object.assign({}, cfg, { method: 'POST', data: data })); };
    fn.create = function() { return makeAxios(); };
    fn.defaults = { headers: { common: {} } };
    return fn;
  }

  var cryptoJsShim = {
    MD5: function(s) { return { toString: function() { return md5(s); } }; },
    enc: {
      Utf8: { parse: function(s) { return String(s); }, stringify: function(s) { return String(s); } },
      Base64: { parse: function(s) { return atob(String(s)); }, stringify: function(s) { return btoa(String(s)); } }
    }
  };
  var heShim = { decode: function(s) { return String(s||'').replace(/&amp;/g,'&').replace(/&lt;/g,'<').replace(/&gt;/g,'>').replace(/&quot;/g,'"').replace(/&#39;/g,"'"); } };
  var qsShim = {
    stringify: function(o) {
      var arr = [];
      for (var k in o) if (Object.prototype.hasOwnProperty.call(o, k)) arr.push(encodeURIComponent(k)+'='+encodeURIComponent(o[k]));
      return arr.join('&');
    }
  };

  window.__xiangyueLoad = function(scriptId, scriptName) {
    try {
      var code = XiangyueNative.getPendingScript(scriptId);
      var reqHandler = null;
      var initedInfo = null;

      window.lx = {
        EVENT_NAMES: { request: 'request', inited: 'inited', updateAlert: 'updateAlert' },
        version: '2.0.0',
        env: 'mobile',
        currentScriptInfo: { name: scriptName, rawScript: code },
        on: function(ev, fn) { if (ev === 'request') reqHandler = fn; },
        send: function(ev, data) { if (ev === 'inited') initedInfo = data; },
        request: function(url, opts, cb) {
          if (typeof opts === 'function') { cb = opts; opts = {}; }
          window.__xiangyueHttp(url, opts).then(function(r) {
            cb && cb(null, r, r.body);
          }).catch(function(err) {
            cb && cb(err, null, null);
          });
          return function() {};
        },
        utils: {
          buffer: {
            from: function(s, enc) { return String(s); },
            bufToString: function(b, enc) { return String(b); }
          },
          crypto: {
            md5: md5,
            randomBytes: function(n) {
              var a = new Uint8Array(n);
              for (var i = 0; i < n; i++) a[i] = Math.floor(Math.random() * 256);
              return a;
            }
          }
        }
      };

      var mod = { exports: {} };
      var reqFn = function(name) {
        if (name === 'axios') return makeAxios();
        if (name === 'crypto-js') return cryptoJsShim;
        if (name === 'he') return heShim;
        if (name === 'qs') return qsShim;
        if (name === 'dayjs') return function() { return { format: function() { return ''; }, valueOf: function() { return Date.now(); }, unix: function() { return Math.floor(Date.now()/1000); } }; };
        return {};
      };

      var runner = new Function('module', 'exports', 'require', code);
      runner(mod, mod.exports, reqFn);

      if (reqHandler) {
        var srcs = initedInfo && initedInfo.sources ? Object.keys(initedInfo.sources) : ['wy','tx','kg','kw'];
        var qSet = {};
        if (initedInfo && initedInfo.sources) {
          for (var sk in initedInfo.sources) {
            var qs = initedInfo.sources[sk] && initedInfo.sources[sk].qualitys;
            if (Array.isArray(qs)) {
              for (var qi = 0; qi < qs.length; qi++) qSet[qs[qi]] = true;
            }
          }
        }
        var quals = Object.keys(qSet);
        if (!quals.length) quals = ['128k','320k','flac','flac24bit'];
        _scripts[scriptId] = { type: 'lx', reqHandler: reqHandler, sources: srcs, qualities: quals };
        _post({ event: 'scriptLoaded', scriptId: scriptId, ok: true, scriptType: 'lx', sources: srcs, qualities: quals });
      } else {
        var plugin = (mod.exports && mod.exports.default) ? mod.exports.default : mod.exports;
        if (plugin && (typeof plugin.getMediaSource === 'function' || typeof plugin.search === 'function')) {
          var mfMap = { low: '128k', standard: '320k', high: 'flac', super: 'flac24bit' };
          var mfQuals = [];
          if (Array.isArray(plugin.supportedQualities)) {
            for (var mi = 0; mi < plugin.supportedQualities.length; mi++) {
              var mapped = mfMap[plugin.supportedQualities[mi]];
              if (mapped) mfQuals.push(mapped);
            }
          }
          if (!mfQuals.length) mfQuals = ['128k','320k','flac'];
          _scripts[scriptId] = { type: 'musicfree', plugin: plugin, qualities: mfQuals };
          _post({ event: 'scriptLoaded', scriptId: scriptId, ok: true, scriptType: 'musicfree', sources: [plugin.platform || 'mf'], qualities: mfQuals });
        } else {
          _post({ event: 'scriptLoaded', scriptId: scriptId, ok: false, error: '脚本未注册洛雪(lx)或MusicFree音源接口' });
        }
      }
    } catch (e) {
      _post({ event: 'scriptLoaded', scriptId: scriptId, ok: false, error: String(e && e.message ? e.message : e) });
    }
  };

  window.__xiangyueResolve = function(reqId, scriptId) {
    var entry = _scripts[scriptId];
    if (!entry) {
      _post({ event: 'resolveResult', reqId: reqId, ok: false, error: '音源尚未加载到引擎' });
      return;
    }
    try {
      var payload = JSON.parse(XiangyueNative.getPendingScript('payload_' + reqId) || '{}');
      var p;
      if (entry.type === 'lx') {
        p = Promise.resolve(entry.reqHandler({
          source: payload.source || 'tx',
          action: 'musicUrl',
          info: {
            type: payload.quality || '320k',
            musicInfo: payload.musicInfo || {}
          }
        }));
      } else {
        var qMap = { '128k': 'low', '320k': 'standard', 'flac': 'high', 'flac24bit': 'super' };
        p = Promise.resolve(entry.plugin.getMediaSource(payload.musicInfo || {}, qMap[payload.quality] || 'high'));
      }
      p.then(function(res) {
        var finalUrl = '';
        var finalHeaders = null;
        if (typeof res === 'string') {
          finalUrl = res;
        } else if (res && typeof res === 'object') {
          if (typeof res.url === 'string') finalUrl = res.url;
          if (res.headers && typeof res.headers === 'object') {
            var cleanH = {};
            var hasH = false;
            for (var hk in res.headers) {
              if (Object.prototype.hasOwnProperty.call(res.headers, hk) && res.headers[hk] != null) {
                cleanH[String(hk)] = String(res.headers[hk]);
                hasH = true;
              }
            }
            if (hasH) finalHeaders = cleanH;
          }
        }
        if (typeof finalUrl === 'string' && finalUrl.indexOf('http') === 0) {
          var out = { event: 'resolveResult', reqId: reqId, ok: true, url: finalUrl };
          if (finalHeaders) out.headers = finalHeaders;
          _post(out);
        } else {
          _post({ event: 'resolveResult', reqId: reqId, ok: false, error: '音源未返回有效播放直链' });
        }
      }).catch(function(err) {
        _post({ event: 'resolveResult', reqId: reqId, ok: false, error: String(err && err.message ? err.message : err) });
      });
    } catch (e) {
      _post({ event: 'resolveResult', reqId: reqId, ok: false, error: String(e && e.message ? e.message : e) });
    }
  };
})();
</script>
</body></html>
""".trimIndent()

    private fun collectDeviceDiagnosticsInternal(): String {
        val obj = JSONObject()
        try {
            val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageInfo(packageName, 0)
            }
            val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                pkgInfo.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                pkgInfo.versionCode.toLong()
            }
            obj.put("packageName", packageName)
            obj.put("appVersionName", pkgInfo.versionName ?: "1.0.3")
            obj.put("appVersionCode", versionCode)
        } catch (_: Exception) {
            obj.put("packageName", packageName)
        }

        obj.put("manufacturer", Build.MANUFACTURER ?: "Unknown")
        obj.put("brand", Build.BRAND ?: "Unknown")
        obj.put("model", Build.MODEL ?: "Unknown")
        obj.put("device", Build.DEVICE ?: "Unknown")
        obj.put("androidRelease", Build.VERSION.RELEASE ?: "Unknown")
        obj.put("sdkInt", Build.VERSION.SDK_INT)
        obj.put("abis", Build.SUPPORTED_ABIS?.joinToString(", ") ?: "unknown")

        try {
            val am = getSystemService(ACTIVITY_SERVICE) as? ActivityManager
            if (am != null) {
                val mi = ActivityManager.MemoryInfo()
                am.getMemoryInfo(mi)
                obj.put("totalMemMb", mi.totalMem / (1024 * 1024))
                obj.put("availMemMb", mi.availMem / (1024 * 1024))
            }
        } catch (_: Exception) {}

        try {
            val pid = android.os.Process.myPid().toString()
            val proc = ProcessBuilder("logcat", "-d", "-v", "time", "-t", "360", "--pid=$pid")
                .redirectErrorStream(true)
                .start()
            val rawText = proc.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            proc.waitFor(2, TimeUnit.SECONDS)
            val noisePatterns = listOf(
                "MIUIInput",
                "ViewRootImplStubImpl",
                "ViewRootImpl",
                "InsetsController",
                "InsetsAnimationCtrlImpl",
                "RenderInspector",
                "VRI[",
                "ImeTracker",
                "HandWritingStubImpl",
                "Choreographer",
                "InteractionJankMonitor",
                "InputMethodManager",
                "AutofillManager",
                "AssetManager2",
                "DynamicFramerate",
                "OplusViewDragTouchViewHelper",
                "OplusWindowManager",
                "PowerHalMgrImpl",
                "ScrollIdentify",
                "PipelineWatcher",
                "AidlBufferPool",
                "VelocityTracker",
                "WindowOnBackDispatcher"
            )
            val filteredLines = rawText
                .lineSequence()
                .filter { line ->
                    line.isNotBlank() && noisePatterns.none { noise -> line.contains(noise) }
                }
                .toList()
            val recentLines = if (filteredLines.size > 90) {
                filteredLines.takeLast(90)
            } else {
                filteredLines
            }
            val joined = recentLines.joinToString("\n")
            val trimmed = if (joined.length > 6000) joined.takeLast(6000) else joined
            obj.put("recentLogcat", trimmed)
        } catch (_: Exception) {
            obj.put("recentLogcat", "")
        }

        return obj.toString()
    }

    private fun installApkInternal(filePath: String): String {
        return try {
            val file = File(filePath)
            if (!file.exists()) {
                return JSONObject().put("ok", false).put("error", "安装包文件不存在").toString()
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(intent)
            JSONObject().put("ok", true).toString()
        } catch (e: Exception) {
            JSONObject().put("ok", false).put("error", e.message ?: "无法调起安装器").toString()
        }
    }

    private fun saveImageToGalleryInternal(bytes: ByteArray, fileName: String): String {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = android.content.ContentValues().apply {
                    put(android.provider.MediaStore.Images.Media.DISPLAY_NAME, fileName)
                    put(android.provider.MediaStore.Images.Media.MIME_TYPE, "image/png")
                    put(android.provider.MediaStore.Images.Media.RELATIVE_PATH, "Pictures/XiangYue")
                    put(android.provider.MediaStore.Images.Media.IS_PENDING, 1)
                }
                val resolver = contentResolver
                val uri = resolver.insert(android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                    ?: return JSONObject().put("ok", false).put("error", "无法创建相册图片条目").toString()
                resolver.openOutputStream(uri)?.use { it.write(bytes) }
                values.clear()
                values.put(android.provider.MediaStore.Images.Media.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                JSONObject().put("ok", true).put("message", "已保存到相册 Pictures/XiangYue/$fileName").toString()
            } else {
                val dir = File(
                    android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_PICTURES),
                    "XiangYue"
                )
                if (!dir.exists()) dir.mkdirs()
                val outFile = File(dir, fileName)
                FileOutputStream(outFile).use { it.write(bytes) }
                android.media.MediaScannerConnection.scanFile(this, arrayOf(outFile.absolutePath), arrayOf("image/png"), null)
                JSONObject().put("ok", true).put("message", "已保存到相册 ${outFile.absolutePath}").toString()
            }
        } catch (e: Exception) {
            JSONObject().put("ok", false).put("error", e.message ?: "保存相册失败").toString()
        }
    }

    private fun openExternalUrlInternal(url: String): Boolean {
        return try {
            if (url.isBlank()) return false
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun runSuScriptWithArgs(suCmd: List<String>, script: String, timeoutSec: Long = 12L): Pair<Int, String> {
        return try {
            val proc = ProcessBuilder(suCmd)
                .redirectErrorStream(true)
                .start()
            proc.outputStream.bufferedWriter(Charsets.UTF_8).use { writer ->
                writer.write("export PATH=/system/bin:/system/xbin:/vendor/bin:/data/adb/ksu/bin:\$PATH\n")
                writer.write(script)
                writer.write("\nexit\n")
                writer.flush()
            }
            val outputBuf = StringBuilder()
            val readerThread = Thread {
                try {
                    proc.inputStream.bufferedReader(Charsets.UTF_8).use { br ->
                        val ch = CharArray(4096)
                        while (true) {
                            val n = br.read(ch)
                            if (n < 0) break
                            if (outputBuf.length < 131072) {
                                outputBuf.append(ch, 0, n)
                            }
                        }
                    }
                } catch (_: Exception) {}
            }
            readerThread.start()
            val finished = proc.waitFor(timeoutSec, TimeUnit.SECONDS)
            if (!finished) {
                proc.destroyForcibly()
                return Pair(-1, "TIMEOUT")
            }
            readerThread.join(1000L)
            Pair(proc.exitValue(), outputBuf.toString())
        } catch (e: Exception) {
            Pair(-2, e.message ?: "SU_UNAVAILABLE")
        }
    }

    /// 自动使用 su -M (--mount-master) 进入全局挂载命名空间，无视 Android 应用隔离与系统权限限制
    private fun runSuScript(script: String, timeoutSec: Long = 14L): Pair<Int, String> {
        val candidates = listOf(
            listOf("su", "-M"),
            listOf("su", "--mount-master"),
            listOf("su")
        )
        var lastResult = Pair(-2, "SU_UNAVAILABLE")
        for (cmd in candidates) {
            val res = runSuScriptWithArgs(cmd, script, timeoutSec)
            lastResult = res
            if (res.second.contains("uid=0")) {
                return res
            }
        }
        return lastResult
    }

    private fun extractMobileAppAuthWithRootInternal(platformId: String, preferLite: Boolean): String {
        return when (platformId) {
            "kugou" -> extractKugouAuthWithRoot()
            "netease" -> extractNetEaseAuthWithRoot()
            "qqmusic" -> extractQqMusicAuthWithRoot()
            "kuwo" -> extractKuwoAuthWithRoot()
            "qishui" -> extractQishuiAuthWithRoot()
            else -> JSONObject()
                .put("ok", false)
                .put("error", "当前平台暂未适配 Root 自动提取，请直接在下方粘贴移动端 App 认证信息")
                .toString()
        }
    }

    private fun extractKugouAuthWithRoot(): String {
        // 酷狗仅保留标准版 com.kugou.android（appid=1005），通过全局挂载命名空间直读 /data/user/0 与 /data/data
        val pkg = "com.kugou.android"
        val script = """
            id
            FOUND_DIR=""
            for base in /data/user/0 /data/data /data/mirror/data_ce/null/0; do
              if [ -d "${'$'}base/$pkg" ]; then
                FOUND_DIR="${'$'}base/$pkg"
                echo "FOUND_PKG=$pkg"
                echo "FOUND_DIR=${'$'}FOUND_DIR"
                break
              fi
            done
            if [ -n "${'$'}FOUND_DIR" ]; then
              dir="${'$'}FOUND_DIR/cache/.cronet/disk_cache"
              if [ -d "${'$'}dir" ]; then
                for f in ${'$'}(ls -t "${'$'}dir"/*_0 2>/dev/null | head -n 120); do
                  if grep -a -q "token=" "${'$'}f" 2>/dev/null; then
                    line=${'$'}(head -c 3072 "${'$'}f" 2>/dev/null | tr '\0' '\n' | grep -a -E "kugou\.com.*token=" | head -n 1)
                    if [ -n "${'$'}line" ]; then
                      echo "CRONET_PKG=$pkg"
                      echo "CRONET_URL=${'$'}line"
                    fi
                  fi
                done
              fi
              if [ -f "${'$'}FOUND_DIR/shared_prefs/LOGINUSERSINFO.xml" ]; then
                echo "LOGIN_XML_START=$pkg"
                cat "${'$'}FOUND_DIR/shared_prefs/LOGINUSERSINFO.xml" 2>/dev/null
                echo "LOGIN_XML_END"
              fi
            fi
        """.trimIndent()

        val (exitCode, out) = runSuScript(script, 14L)
        if (exitCode == -2 || (!out.contains("uid=0") && exitCode != 0)) {
            return JSONObject()
                .put("ok", false)
                .put("error", "未获取到 Root 权限（请在 KernelSU / Magisk 中允许《享乐》获取超级用户权限后重试）")
                .toString()
        }

        val foundPkgs = mutableSetOf<String>()
        var currentPkg = pkg
        val urlRegex = Regex("""https?://[A-Za-z0-9._~:/?#\[\]@!$&'()*+,;=%-]+""")
        val cleanTokenRegex = Regex("""^[A-Za-z0-9_-]+""")

        for (rawLine in out.lineSequence()) {
            val line = rawLine.trim()
            if (line.startsWith("FOUND_PKG=")) {
                foundPkgs.add(line.removePrefix("FOUND_PKG=").trim())
                continue
            }
            if (line.startsWith("CRONET_PKG=")) {
                currentPkg = line.removePrefix("CRONET_PKG=").trim()
                continue
            }
            if (line.startsWith("CRONET_URL=")) {
                val rawUrl = line.removePrefix("CRONET_URL=").trim()
                val matchedUrl = urlRegex.find(rawUrl)?.value ?: continue
                val uri = try { Uri.parse(matchedUrl) } catch (_: Exception) { null } ?: continue
                val uidRaw = (uri.getQueryParameter("userid") ?: uri.getQueryParameter("kugouId") ?: "").trim()
                val uid = Regex("""^\d+""").find(uidRaw)?.value ?: ""
                val tkRaw = (uri.getQueryParameter("token") ?: "").trim()
                val tk = cleanTokenRegex.find(tkRaw)?.value ?: ""
                if (uid.isEmpty() || uid == "0" || tk.length < 16) continue

                val dfidRaw = (uri.getQueryParameter("dfid") ?: "").trim()
                val dfid = cleanTokenRegex.find(dfidRaw)?.value ?: "-"
                val midRaw = (uri.getQueryParameter("mid") ?: "").trim()
                val mid = cleanTokenRegex.find(midRaw)?.value ?: ""
                val appidRaw = (uri.getQueryParameter("appid") ?: "").trim()
                val appid = Regex("""^\d+""").find(appidRaw)?.value ?: "1005"
                val verRaw = (uri.getQueryParameter("clientver") ?: "").trim()
                val clientVer = Regex("""^\d+""").find(verRaw)?.value ?: "22009"

                return JSONObject()
                    .put("ok", true)
                    .put("package", currentPkg)
                    .put("userid", uid)
                    .put("token", tk)
                    .put("dfid", dfid)
                    .put("mid", mid)
                    .put("appid", appid)
                    .put("clientver", clientVer)
                    .put("message", "已通过 Root 从本机酷狗标准版提取移动端认证（UID $uid · appid=$appid）")
                    .toString()
            }
        }

        if (foundPkgs.isEmpty()) {
            return JSONObject()
                .put("ok", false)
                .put("error", "未在 /data/user/0 或 /data/data 中检测到酷狗音乐标准版（com.kugou.android），请确认已安装标准版并授予全局 Root 权限")
                .toString()
        }

        val uidMatch = Regex("""uid"\s+value="(\d+)"""").find(out)
        val detectedUid = uidMatch?.groupValues?.getOrNull(1) ?: ""
        val hint = if (detectedUid.isNotEmpty() && detectedUid != "0") {
            "检测到本机酷狗标准版已登录（UID $detectedUid），但本地网络缓存中暂无带 Token 的请求记录。请先打开酷狗 App 点一下「我的」页面刷新后再回来点「Root 一键获取」。"
        } else {
            "已检测到酷狗标准版，但未找到有效的登录态缓存。请确认酷狗 App 已登录并刷新一次「我的」页面后再试。"
        }
        return JSONObject()
            .put("ok", false)
            .put("error", hint)
            .toString()
    }

    /// 读取本机网易云音乐进程内的官方设备身份：反作弊 token（x-antiCheatToken）+ 官方 x-deviceId。
    private fun extractNetEaseAuthWithRoot(): String {
        val pkg = "com.netease.cloudmusic"
        val script = """
            id
            FOUND_DIR=""
            for base in /data/user/0 /data/data /data/mirror/data_ce/null/0; do
              if [ -d "${'$'}base/$pkg" ]; then
                FOUND_DIR="${'$'}base/$pkg"
                echo "FOUND_PKG=$pkg"
                break
              fi
            done
            if [ -n "${'$'}FOUND_DIR" ]; then
              mmkv="${'$'}FOUND_DIR/files/mmkv/cm_cookie_storage"
              if [ -f "${'$'}mmkv" ]; then
                echo "MMKV_FOUND=1"
                tr '\0' '\n' < "${'$'}mmkv" 2>/dev/null | grep -a -E '"name":"(MUSIC_U|__csrf)"'
              fi
            fi
        """.trimIndent()

        val (exitCode, out) = runSuScript(script, 12L)
        if (exitCode == -2 || (!out.contains("uid=0") && exitCode != 0)) {
            return JSONObject()
                .put("ok", false)
                .put("error", "未获取到 Root 权限（请在 KernelSU / Magisk 中允许《享乐》获取超级用户权限后重试）")
                .toString()
        }
        if (!out.contains("FOUND_PKG=$pkg")) {
            return JSONObject()
                .put("ok", false)
                .put("error", "未检测到已安装的网易云音乐 App（$pkg）")
                .toString()
        }

        // MMKV 为追加写入，同 key 取最后一次出现的最新值
        val musicUList = Regex(""""name"\s*:\s*"MUSIC_U"[^\{\}]*?"value"\s*:\s*"([^"]{32,1200})"""")
            .findAll(out)
            .map { it.groupValues[1].trim() }
            .filter { it.length >= 32 }
            .toList()
        val bestMusicU = musicUList.lastOrNull() ?: ""
        if (bestMusicU.isEmpty()) {
            return JSONObject()
                .put("ok", false)
                .put("error", "已检测到网易云音乐 App，但未在 cm_cookie_storage 中找到有效的 MUSIC_U。请先打开网易云 App 确认已登录并刷新「我的」页面后再试。")
                .toString()
        }
        val csrfList = Regex(""""name"\s*:\s*"__csrf"[^\{\}]*?"value"\s*:\s*"([0-9A-Za-z]{16,64})"""")
            .findAll(out)
            .map { it.groupValues[1].trim() }
            .toList()
        val csrf = csrfList.lastOrNull() ?: ""
        val cookie = buildString {
            append("MUSIC_U=").append(bestMusicU)
            if (csrf.isNotEmpty()) append("; __csrf=").append(csrf)
            append("; os=android; appver=9.6.48; versioncode=9006048; osver=16; channel=xiaomi")
        }
        return JSONObject()
            .put("ok", true)
            .put("package", pkg)
            .put("token", bestMusicU)
            .put("cookie", cookie)
            .put("message", "已通过 Root 从本机网易云音乐提取移动端 MUSIC_U 认证")
            .toString()
    }

    private fun extractQqMusicAuthWithRoot(): String {
        val pkg = "com.tencent.qqmusic"
        val script = """
            id
            FOUND_DIR=""
            for base in /data/user/0 /data/data /data/mirror/data_ce/null/0; do
              if [ -d "${'$'}base/$pkg" ]; then
                FOUND_DIR="${'$'}base/$pkg"
                echo "FOUND_PKG=$pkg"
                break
              fi
            done
            if [ -n "${'$'}FOUND_DIR" ]; then
              mmkv="${'$'}FOUND_DIR/files/mmkv/UserPreference"
              if [ -f "${'$'}mmkv" ]; then
                echo "MMKV_B64_BEGIN"
                base64 "${'$'}mmkv" 2>/dev/null
                echo "MMKV_B64_END"
              fi
            fi
        """.trimIndent()

        val (exitCode, out) = runSuScript(script, 12L)
        if (exitCode == -2 || (!out.contains("uid=0") && exitCode != 0)) {
            return JSONObject()
                .put("ok", false)
                .put("error", "未获取到 Root 权限（请在 KernelSU / Magisk 中允许《享乐》获取超级用户权限后重试）")
                .toString()
        }
        if (!out.contains("FOUND_PKG=$pkg")) {
            return JSONObject()
                .put("ok", false)
                .put("error", "未检测到已安装的 QQ 音乐 App（$pkg）")
                .toString()
        }

        // 通过 base64 原样取回 MMKV 二进制，避免 toybox tr -cd '[:print:]' 语法差异把字节滤光；
        // 再以 ISO-8859-1 做 1:1 字节映射解析，保证偏移与正则边界准确。
        val b64Begin = out.indexOf("MMKV_B64_BEGIN")
        val b64End = out.indexOf("MMKV_B64_END")
        val b64Text = if (b64Begin >= 0 && b64End > b64Begin) {
            out.substring(b64Begin + "MMKV_B64_BEGIN".length, b64End)
                .replace(Regex("""\s+"""), "")
        } else ""
        val mmkvText = if (b64Text.isNotEmpty()) {
            try {
                String(Base64.decode(b64Text, Base64.DEFAULT), Charsets.ISO_8859_1)
            } catch (_: Exception) {
                ""
            }
        } else ""

        // MMKV 为追加写入：同一 key 条目就近配对后面的 token（不超过下一个 key 条目起始位置），取最后一组完整配对。
        val uinRegex = Regex("""KEY_(?:OPEN_SDK_)?MUSIC_(?:KEY|ID)(\d{5,15})@QMusicSPMMKV""")
        val tokenRegex = Regex("""Q_H_L_[A-Za-z0-9_-]{40,260}""")
        val uinMatches = uinRegex.findAll(mmkvText).toList()
        val tokenMatches = tokenRegex.findAll(mmkvText).toList()
        val pairs = mutableListOf<Pair<String, String>>()
        for (i in uinMatches.indices) {
            val uMatch = uinMatches[i]
            val uinVal = uMatch.groupValues[1].trim()
            if (uinVal.length < 5 || uinVal == "0") continue
            val startAfter = uMatch.range.last + 1
            val nextUinStart = uinMatches.getOrNull(i + 1)?.range?.first ?: (startAfter + 8192)
            val limit = minOf(nextUinStart, startAfter + 8192)
            val tokMatch = tokenMatches.firstOrNull { it.range.first in startAfter until limit }
            if (tokMatch != null) {
                pairs.add(uinVal to tokMatch.value)
            }
        }
        val lastPair = pairs.lastOrNull()
        val uin = lastPair?.first
            ?: uinMatches.lastOrNull { it.groupValues[1] != "0" }?.groupValues?.get(1)?.trim().orEmpty()
        val qmKeyst = lastPair?.second ?: tokenMatches.lastOrNull()?.value.orEmpty()

        if (uin.isEmpty() || qmKeyst.isEmpty()) {
            return JSONObject()
                .put("ok", false)
                .put("error", "已检测到 QQ 音乐 App，但未在 UserPreference 中找到完整的 uin 与 Q_H_L_ 密钥。请先打开 QQ 音乐 App 确认已登录并刷新「我的」页面后再试。")
                .toString()
        }
        val cookie = "uin=$uin; qm_keyst=$qmKeyst; qqmusic_key=$qmKeyst"
        return JSONObject()
            .put("ok", true)
            .put("package", pkg)
            .put("userid", uin)
            .put("token", qmKeyst)
            .put("cookie", cookie)
            .put("message", "已通过 Root 从本机 QQ 音乐提取移动端认证（UIN $uin）")
            .toString()
    }

    private fun extractKuwoAuthWithRoot(): String {
        val pkg = "cn.kuwo.player"
        val script = """
            id
            FOUND_DIR=""
            for base in /data/user/0 /data/data /data/mirror/data_ce/null/0; do
              if [ -d "${'$'}base/$pkg" ]; then
                FOUND_DIR="${'$'}base/$pkg"
                echo "FOUND_PKG=$pkg"
                break
              fi
            done
            if [ -n "${'$'}FOUND_DIR" ]; then
              mmkv="${'$'}FOUND_DIR/files/mmkv/cn.kuwo.player.mmkv.defaultconfig"
              if [ -f "${'$'}mmkv" ]; then
                echo "MMKV_FOUND=1"
                strings "${'$'}mmkv" 2>/dev/null | grep -a -E -A 2 "#(current_login_uid|current_login_sid|login_uid|login_sid|login_nickname)$"
              fi
            fi
        """.trimIndent()

        val (exitCode, out) = runSuScript(script, 12L)
        if (exitCode == -2 || (!out.contains("uid=0") && exitCode != 0)) {
            return JSONObject()
                .put("ok", false)
                .put("error", "未获取到 Root 权限（请在 KernelSU / Magisk 中允许《享乐》获取超级用户权限后重试）")
                .toString()
        }
        if (!out.contains("FOUND_PKG=$pkg")) {
            return JSONObject()
                .put("ok", false)
                .put("error", "未检测到已安装的酷我音乐 App（$pkg）")
                .toString()
        }

        val lines = out.lines().map { it.trim() }
        var uid = ""
        var sid = ""
        var nick = ""
        for (i in lines.indices) {
            val l = lines[i]
            val next = if (i + 1 < lines.size) lines[i + 1].trim() else ""
            if (next.isEmpty() || next == "--" || next.startsWith("#")) continue
            when {
                l.endsWith("#current_login_uid") || l.endsWith("#login_uid") -> {
                    val m = Regex("""(\d{5,15})""").find(next)?.groupValues?.getOrNull(1)
                    if (!m.isNullOrEmpty() && m != "0") uid = m
                }
                l.endsWith("#current_login_sid") || l.endsWith("#login_sid") -> {
                    val m = Regex("""([A-Za-z0-9_-]{6,64})""").find(next)?.groupValues?.getOrNull(1)
                    if (!m.isNullOrEmpty() && m != "0") sid = m
                }
                l.endsWith("#login_nickname") -> {
                    if (next.length <= 64) nick = next
                }
            }
        }

        if (uid.isEmpty() || sid.isEmpty()) {
            return JSONObject()
                .put("ok", false)
                .put("error", "已检测到酷我音乐 App，但未在 defaultconfig 中找到有效的 login_uid / login_sid。请先打开酷我 App 确认已登录并刷新「我的」页面后再试。")
                .toString()
        }
        val cookie = buildString {
            append("uid=").append(uid)
            append("; sid=").append(sid)
            append("; loginUid=").append(uid)
            append("; loginSid=").append(sid)
            append("; websid=").append(sid)
            if (nick.isNotEmpty()) append("; nickname=").append(nick)
        }
        return JSONObject()
            .put("ok", true)
            .put("package", pkg)
            .put("userid", uid)
            .put("token", sid)
            .put("nickname", nick)
            .put("cookie", cookie)
            .put("message", "已通过 Root 从本机酷我音乐提取移动端认证（UID $uid）")
            .toString()
    }

    /// 通过 Root 读取本机官方汽水音乐（com.luna.music）的登录会话 Cookie、账号 UID、昵称与 X-Tt-Token。
    /// cookieStore.xml 存的是 hex 编码的 Java 序列化 HttpCookie（TC_STRING 序列依次为 [name, value, domain, path]）。
    private fun extractQishuiAuthWithRoot(): String {
        val pkg = "com.luna.music"
        val script = """
            id
            FOUND_DIR=""
            for base in /data/user/0 /data/data /data/mirror/data_ce/null/0; do
              if [ -d "${'$'}base/$pkg" ]; then
                FOUND_DIR="${'$'}base/$pkg"
                echo "FOUND_PKG=$pkg"
                break
              fi
            done
            if [ -n "${'$'}FOUND_DIR" ]; then
              SP="${'$'}FOUND_DIR/shared_prefs"
              echo "===COOKIE_XML==="
              if [ -f "${'$'}SP/cookieStore.xml" ]; then cat "${'$'}SP/cookieStore.xml"; fi
              echo "===CSRF_XML==="
              if [ -f "${'$'}SP/CsrfTokenManager_sp.xml" ]; then cat "${'$'}SP/CsrfTokenManager_sp.xml"; fi
              echo "===LOCAL_USER==="
              if [ -f "${'$'}SP/local_user.xml" ]; then cat "${'$'}SP/local_user.xml"; fi
              echo "===ACCOUNT_SETTING==="
              if [ -f "${'$'}SP/com.bytedance.sdk.account_setting.xml" ]; then cat "${'$'}SP/com.bytedance.sdk.account_setting.xml"; fi
              echo "===TOKEN_SP==="
              if [ -f "${'$'}SP/token_shared_preference.xml" ]; then cat "${'$'}SP/token_shared_preference.xml"; fi
            fi
        """.trimIndent()

        val (exitCode, out) = runSuScript(script, 12L)
        if (exitCode == -2 || (!out.contains("uid=0") && exitCode != 0)) {
            return JSONObject()
                .put("ok", false)
                .put("error", "未获取到 Root 权限（请在 KernelSU / Magisk 中允许《享乐》获取超级用户权限后重试）")
                .toString()
        }
        if (!out.contains("FOUND_PKG=$pkg")) {
            return JSONObject()
                .put("ok", false)
                .put("error", "未检测到已安装的官方汽水音乐 App（$pkg）")
                .toString()
        }

        val tags = listOf("COOKIE_XML", "CSRF_XML", "LOCAL_USER", "ACCOUNT_SETTING", "TOKEN_SP")
        fun section(tag: String): String {
            val marker = "===$tag==="
            val start = out.indexOf(marker)
            if (start < 0) return ""
            val contentStart = start + marker.length
            var end = out.length
            for (other in tags) {
                if (other == tag) continue
                val idx = out.indexOf("===${other}===", contentStart)
                if (idx >= 0 && idx < end) end = idx
            }
            return out.substring(contentStart, end)
        }

        fun unescapeXml(s: String): String = s
            .replace("&quot;", "\"")
            .replace("&apos;", "'")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&amp;", "&")

        fun parseXmlStrings(xml: String): Map<String, String> {
            val map = linkedMapOf<String, String>()
            val re = Regex("""<string\s+name="([^"]+)"[^>]*>([\s\S]*?)</string>""")
            for (m in re.findAll(xml)) {
                map[unescapeXml(m.groupValues[1])] = unescapeXml(m.groupValues[2]).trim()
            }
            return map
        }

        // 严格以官方 AccountSDK 的 is_login 布尔标志与 user_id(>0) 为登录真值：
        // 退出登录后 cookieStore.xml 仍残留旧 sessionid、local_user.xml 残留旧昵称，绝不能单凭 cookie 判登录成功。
        val accountSettingXml = section("ACCOUNT_SETTING")
        val isOfficialLoggedIn = Regex("<boolean\\s+name=\"is_login\"\\s+value=\"true\"").containsMatchIn(accountSettingXml)
        val sdkUserId = Regex("<long\\s+name=\"user_id\"\\s+value=\"(\\d+)\"").find(accountSettingXml)?.groupValues?.getOrNull(1).orEmpty()
        if (!isOfficialLoggedIn || sdkUserId.isEmpty() || sdkUserId == "0") {
            return JSONObject()
                .put("ok", false)
                .put("officialLoggedOut", true)
                .put("error", "汽水官方 App 当前处于未登录状态（已核验官方 is_login=false、user_id=${sdkUserId.ifEmpty { "0" }}）。退出后残留的旧 Cookie 与历史昵称缓存不算登录，请先在汽水官方 App 内完成登录。")
                .toString()
        }

        fun decodeSerializedCookieStrings(hex: String): List<String> {
            val clean = hex.trim()
            if (clean.length < 40 || clean.length % 2 != 0) return emptyList()
            if (!clean.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }) return emptyList()
            val bytes = ByteArray(clean.length / 2)
            try {
                for (i in bytes.indices) {
                    bytes[i] = clean.substring(i * 2, i * 2 + 2).toInt(16).toByte()
                }
            } catch (_: Exception) {
                return emptyList()
            }
            val result = mutableListOf<String>()
            var i = 0
            while (i + 3 <= bytes.size) {
                if ((bytes[i].toInt() and 0xFF) == 0x74) {
                    val len = ((bytes[i + 1].toInt() and 0xFF) shl 8) or (bytes[i + 2].toInt() and 0xFF)
                    if (len in 1..4096 && i + 3 + len <= bytes.size) {
                        val sub = bytes.copyOfRange(i + 3, i + 3 + len)
                        if (sub.all { (it.toInt() and 0xFF) in 32..126 }) {
                            result.add(String(sub, Charsets.UTF_8))
                            i += 3 + len
                            continue
                        }
                    }
                }
                i++
            }
            return result
        }

        val cookieValues = linkedMapOf<String, Pair<String, Int>>()
        for ((fullKey, hexVal) in parseXmlStrings(section("COOKIE_XML"))) {
            val cookieName = fullKey.substringAfterLast('|').trim()
            if (cookieName.isEmpty()) continue
            val ss = decodeSerializedCookieStrings(hexVal)
            val idx = ss.indexOfFirst { it == cookieName }
            if (idx < 0 || idx + 1 >= ss.size) continue
            val value = ss[idx + 1].trim()
            if (value.isEmpty() || value.contains(';') || value.contains('\n')) continue
            val domain = if (idx + 2 < ss.size) ss[idx + 2] else ""
            // 仅接受汽水/抖音官方域 Cookie，排除 starplaylet/ecombdapi/amemv 等无关域残留 sessionid 串号
            val priority = when {
                domain.contains("qishui.com") -> 3
                domain.contains("douyin.com") || domain.contains("luna") -> 2
                else -> 0
            }
            if (priority == 0) continue
            val prev = cookieValues[cookieName]
            if (prev == null || priority >= prev.second) {
                cookieValues[cookieName] = Pair(value, priority)
            }
        }

        val csrfToken = parseXmlStrings(section("CSRF_XML"))["csrf_token"].orEmpty()
        if (csrfToken.isNotEmpty() && !cookieValues.containsKey("passport_csrf_token")) {
            cookieValues["passport_csrf_token"] = Pair(csrfToken, 2)
        }

        val sessionId = cookieValues["sessionid"]?.first.orEmpty()
        if (sessionId.length < 16) {
            return JSONObject()
                .put("ok", false)
                .put("officialLoggedOut", true)
                .put("error", "官方虽标记已登录，但未在 qishui.com / douyin.com 官方域找到有效 sessionid（会话可能刚退出或被清理）。请重新在汽水官方 App 内登录后再获取。")
                .toString()
        }

        val localUserMap = parseXmlStrings(section("LOCAL_USER"))
        val accountUid = sdkUserId
        val chosenLocalEntry = localUserMap.entries.firstOrNull { it.key == "${accountUid}_local_user_info" }
            ?: localUserMap.entries.firstOrNull { it.key.startsWith("${accountUid}_") && it.key.endsWith("_local_user_info") }
        val userJsonStr = chosenLocalEntry?.value
        val uid = accountUid
        var nick = ""
        if (!userJsonStr.isNullOrEmpty()) {
            try {
                val jo = JSONObject(userJsonStr)
                val localUid = jo.optString("uid", "").trim()
                if (localUid.isEmpty() || localUid == accountUid) {
                    nick = jo.optString("nickname", "").trim().ifEmpty { jo.optString("name", "").trim() }
                }
            } catch (_: Exception) {}
        }
        if (nick.isEmpty()) {
            val accountStrings = parseXmlStrings(accountSettingXml)
            val sn = (accountStrings["screen_name"] ?: accountStrings["user_name"]).orEmpty().trim()
            nick = sn
        }
        val xtToken = parseXmlStrings(section("TOKEN_SP"))["X-Tt-Token"].orEmpty()
        val cookieStr = cookieValues.entries.joinToString("; ") { "${it.key}=${it.value.first}" }

        return JSONObject()
            .put("ok", true)
            .put("officialLoggedOut", false)
            .put("package", pkg)
            .put("cookie", cookieStr)
            .put("userid", uid)
            .put("appid", "8478")
            .put("token", sessionId)
            .put("nickname", nick)
            .put("xt_token", xtToken)
            .put("message", "已通过 Root 严格核验汽水官方登录态（is_login=true，UID $uid${if (nick.isNotEmpty()) " · $nick" else ""}），已提取真实有效会话")
            .toString()
    }

    private fun bringQishuiHostToFront() {
        mainHandler.post {
            runCatching {
                val it = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                startActivity(it)
            }
        }
    }

    /// 官方协同登录：直接拉起汽水官方原生登录页（官方自带 TicketGuard / MetaSec 签名与风控核身链路），
    /// 后台通过 Root 轮询官方 cookieStore.xml 检测 sessionid 落盘，一旦登录完成自动拉回享乐并返回会话凭证。
    /// 彻底避免第三方 App 裸 HTTP 请求 /passport/* 被统一拦截（1000016 / 4044 / 2156 / -1）。
    private fun startQishuiOfficialLoginInternal(mode: String, timeoutSec: Int, gen: Int, phone: String = ""): String {
        val cleanPhone = phone.trim()
        if (mode == "phone" && !Regex("^1\\d{10}$").matches(cleanPhone)) {
            return JSONObject()
                .put("ok", false)
                .put("invalidPhone", true)
                .put("error", "请先输入正确的 11 位手机号，再获取短信验证码登录（未输入手机号绝不直接判定登录成功）。")
                .toString()
        }

        val initial = runCatching { JSONObject(extractQishuiAuthWithRoot()) }.getOrNull()
        if (initial != null && initial.optBoolean("ok") && initial.optString("userid", "").let { it.isNotEmpty() && it != "0" }) {
            val uid = initial.optString("userid", "")
            val nick = initial.optString("nickname", "").trim()
            if (mode == "phone") {
                // 手机号登录绝不静默复用旧会话冒充“短信验证成功”
                return JSONObject()
                    .put("ok", false)
                    .put("needLogoutFirst", true)
                    .put(
                        "error",
                        "官方汽水当前已登录账号「${if (nick.isNotEmpty()) nick else uid}」（UID $uid，is_login=true）。手机号验证码登录不会跳过手机号与短信验证直接复用旧会话。请先在汽水官方 App「我的 → 设置 → 退出登录」退出当前账号，再回来输入手机号获取验证码；若只是想导入当前官方已登录会话，请点下方「Root 一键获取认证信息」。"
                    )
                    .toString()
            }
            bringQishuiHostToFront()
            return initial
                .put("mode", mode)
                .put("alreadyLoggedIn", true)
                .put("message", "已核验汽水官方 App 当前真实登录态（官方 is_login=true），抖音一键登录直接生效（UID $uid${if (nick.isNotEmpty()) " · $nick" else ""}）。如需切换抖音账号，请先在汽水官方 App 内退出当前账号后再点本按钮。")
                .toString()
        } else if (initial != null && initial.optString("error").contains("未获取到 Root")) {
            return JSONObject()
                .put("ok", false)
                .put("needRoot", true)
                .put("error", "未获取到 Root 权限：非 Root 设备无法跨应用核验汽水官方私有会话（裸 HTTP 登录会被官方 TicketGuard 签名网关拦截）。请在 KernelSU/Magisk 中授予享乐 Root 权限后重试，或使用歌单分享链接免登录导入。")
                .toString()
        }

        // 拉起官方 NewAccountLoginActivity（非导出 Activity 需通过 Root am start 启动；手机号模式附带手机号预填 extra）
        val nowMs = System.currentTimeMillis()
        val phoneExtras = if (mode == "phone") " --es mobile $cleanPhone --es phone $cleanPhone" else ""
        val methodExtra = if (mode == "phone") "phone_login" else "account_login"
        val amCmd = "am start -n com.luna.music/com.luna.biz.profile.impl.account.NewAccountLoginActivity " +
            "--es enter_from xiangyue_official --es enter_method $methodExtra" +
            "$phoneExtras --es loginTips xiangyue_auto_login --el start_timestamp $nowMs"
        val (amExit, amOut) = runSuScript("id\n$amCmd", 10L)
        val launchFailed = amExit != 0 || amOut.contains("Error:") || amOut.contains("Exception")
        if (launchFailed) {
            runCatching {
                val li = packageManager.getLaunchIntentForPackage("com.luna.music")
                if (li != null) {
                    li.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(li)
                }
            }
        }

        val label = if (mode == "phone") "手机号短信验证登录" else "抖音一键登录"
        val deadline = System.currentTimeMillis() + timeoutSec * 1000L
        while (System.currentTimeMillis() < deadline) {
            if (gen != qishuiLoginGeneration) {
                return JSONObject().put("ok", false).put("cancelled", true).put("error", "已取消汽水官方登录").toString()
            }
            Thread.sleep(2000L)
            val cur = runCatching { JSONObject(extractQishuiAuthWithRoot()) }.getOrNull() ?: continue
            if (!cur.optBoolean("ok")) continue
            val sid = cur.optString("token", "").trim()
            val uid = cur.optString("userid", "").trim()
            if (sid.length < 16 || uid.isEmpty() || uid == "0") continue
            // 必须连续两次读到 is_login=true 且 uid 与 sessionid 完全一致，确认新会话真实稳定落盘
            Thread.sleep(1500L)
            if (gen != qishuiLoginGeneration) {
                return JSONObject().put("ok", false).put("cancelled", true).put("error", "已取消汽水官方登录").toString()
            }
            val confirm = runCatching { JSONObject(extractQishuiAuthWithRoot()) }.getOrNull()
            if (confirm != null &&
                confirm.optBoolean("ok") &&
                confirm.optString("token", "").trim() == sid &&
                confirm.optString("userid", "").trim() == uid &&
                confirm.optString("userid", "") != "0"
            ) {
                bringQishuiHostToFront()
                return confirm
                    .put("mode", mode)
                    .put("alreadyLoggedIn", false)
                    .put("message", "已通过汽水官方${label}真实登录校验（官方 is_login=true 且会话连续两次核验稳定），已接回登录会话（UID $uid${if (confirm.optString("nickname").isNotEmpty()) " · " + confirm.optString("nickname") else ""}）")
                    .toString()
            }
        }
        bringQishuiHostToFront()
        val lastCheck = runCatching { JSONObject(extractQishuiAuthWithRoot()) }.getOrNull()
        val stillLoggedOut = lastCheck == null || !lastCheck.optBoolean("ok")
        return JSONObject()
            .put("ok", false)
            .put("timeout", true)
            .put(
                "error",
                if (stillLoggedOut) {
                    "等待 ${timeoutSec} 秒官方${label}仍未完成（已再次核验官方 is_login=false，账号仍处于未登录状态）。本次未伪造登录成功，请在官方登录页完成验证后重试。"
                } else {
                    "已等待 ${timeoutSec} 秒但未确认到稳定一致的新会话，未判定登录成功，请重试。"
                }
            )
            .toString()
    }

    private fun compactQishuiTrack(track: JSONObject): JSONObject? {
        val id = track.optString("id", "").trim()
        val name = (track.optString("name", "").ifEmpty { track.optString("title", "") }).trim()
        if (name.isEmpty()) return null
        val artists = track.optJSONArray("artists")
        val names = mutableListOf<String>()
        if (artists != null) {
            for (i in 0 until artists.length()) {
                val a = artists.optJSONObject(i) ?: continue
                val an = a.optString("name", "").trim()
                if (an.isNotEmpty()) names.add(an)
            }
        }
        val coverObj = track.optJSONObject("url_cover")
        var cover = ""
        if (coverObj != null) {
            val urls = coverObj.optJSONArray("urls")
            val uri = coverObj.optString("uri", "")
            if (urls != null && urls.length() > 0 && uri.isNotEmpty()) {
                cover = urls.optString(0) + uri
            } else {
                cover = coverObj.optString("url", "")
            }
        }
        return JSONObject()
            .put("id", id)
            .put("name", name)
            .put("artist", if (names.isNotEmpty()) names.joinToString(" / ") else "汽水音乐")
            .put("duration", track.optLong("duration", 0L))
            .put("cover", cover)
    }

    private fun extractTrackFromPlayableJson(pj: String): JSONObject? {
        return runCatching {
            val obj = JSONObject(pj)
            val t = obj.optJSONObject("track") ?: return@runCatching null
            compactQishuiTrack(t)
        }.getOrNull()
    }

    /// Root 读取汽水本地 SQLite 缓存 + 官方 NetCache 缓存（只读副本，不修改官方任何文件）：
    /// 1) cached_play_source(type='playlist') + playlistOrderList 存歌单与有序曲目 ID；
    /// 2) cache/NetCacheLoader/<uid> 保存了官方已签名校验后的接口响应（纯 JSON），含当前账号歌单列表、头像昵称与曲目预览；
    /// 3) 歌单完整曲目由 Dart 走免签名 /luna/playlist/detail 游标分页 + 本地缓存合并拉取。
    private fun readQishuiLocalLibraryWithRoot(): String {
        val auth = runCatching { JSONObject(extractQishuiAuthWithRoot()) }.getOrNull()
        if (auth == null || !auth.optBoolean("ok")) {
            val loggedOut = auth?.optBoolean("officialLoggedOut", false) == true
            val msg = auth?.optString("error", "")?.takeIf { it.isNotEmpty() }
                ?: "未获取到汽水 Root 登录会话，请先完成官方登录或 Root 提取"
            return JSONObject().put("ok", false).put("officialLoggedOut", loggedOut).put("error", msg).toString()
        }
        val uid = auth.optString("userid", "").trim().ifEmpty { "0" }
        var nick = auth.optString("nickname", "").trim()
        var avatarUrl = ""
        val dirPath = cacheDir.absolutePath
        val rpPath = "$dirPath/qs_local_rp_$uid.db"
        val mcPath = "$dirPath/qs_local_mc_$uid.db"
        val hisPath = "$dirPath/qs_local_his_$uid.db"
        val his0Path = "$dirPath/qs_local_his0_$uid.db"
        val ncDir = "$dirPath/qs_nc_$uid"

                val script = """
            id
            QSDB=/data/data/com.luna.music/databases
            NCS=/data/data/com.luna.music/cache/NetCacheLoader
            rm -f "$rpPath"* "$mcPath"* "$hisPath"* "$his0Path"* 2>/dev/null
            rm -rf "$ncDir" 2>/dev/null
            copyDb() {
            SRC="${'$'}1"
            DST="${'$'}2"
            if [ -f "${'$'}SRC" ]; then
            cp "${'$'}SRC" "${'$'}DST" 2>/dev/null
            if [ -f "${'$'}SRC-wal" ]; then cp "${'$'}SRC-wal" "${'$'}DST-wal" 2>/dev/null; fi
            fi
            }
            copyDb "${'$'}QSDB/recent_played_${uid}.db" "$rpPath"
            copyDb "${'$'}QSDB/media_collect_state_${uid}.db" "$mcPath"
            copyDb "${'$'}QSDB/history_${uid}.db" "$hisPath"
            copyDb "${'$'}QSDB/history_0.db" "$his0Path"

            if [ -d "${'$'}NCS/${uid}" ]; then
            mkdir -p "$ncDir"
            for f in "${'$'}NCS/${uid}"/*; do
            if [ -f "${'$'}f" ]; then
            BN=${'$'}(basename "${'$'}f")
            cp "${'$'}f" "$ncDir/${'$'}BN" 2>/dev/null
            fi
            done
            fi

            APP_UID=${'$'}(stat -c %u "$dirPath" 2>/dev/null)
            APP_GID=${'$'}(stat -c %g "$dirPath" 2>/dev/null)
            APP_CTX=${'$'}(ls -Zd "$dirPath" 2>/dev/null | cut -d ' ' -f 1)
            for f in "$rpPath" "$rpPath-wal" "$mcPath" "$mcPath-wal" "$hisPath" "$hisPath-wal" "$his0Path" "$his0Path-wal"; do
            if [ -f "${'$'}f" ]; then
            if [ -n "${'$'}APP_UID" ] && [ -n "${'$'}APP_GID" ]; then chown "${'$'}APP_UID:${'$'}APP_GID" "${'$'}f" 2>/dev/null; fi
            if [ -n "${'$'}APP_CTX" ]; then chcon "${'$'}APP_CTX" "${'$'}f" 2>/dev/null; fi
            chmod 660 "${'$'}f" 2>/dev/null
            fi
            done
            if [ -d "$ncDir" ]; then
            if [ -n "${'$'}APP_UID" ] && [ -n "${'$'}APP_GID" ]; then chown -R "${'$'}APP_UID:${'$'}APP_GID" "$ncDir" 2>/dev/null; fi
            if [ -n "${'$'}APP_CTX" ]; then chcon -R "${'$'}APP_CTX" "$ncDir" 2>/dev/null; fi
            chmod 755 "$ncDir" 2>/dev/null
            chmod 664 "$ncDir"/* 2>/dev/null
            fi
            echo "DONE"
            """.trimIndent()
        runSuScript(script, 18L)

        val playlistsArr = JSONArray()
        val seenPl = mutableSetOf<String>()
        val likedIds = mutableListOf<String>()
        val trackMap = linkedMapOf<String, JSONObject>()
        val extraLiked = linkedMapOf<String, JSONObject>()
        val recentArr = JSONArray()
        val seenRecent = mutableSetOf<String>()
        val plTrackIdsMap = linkedMapOf<String, List<String>>()
        val plIsLikedMap = mutableMapOf<String, Boolean>()
        val openErrors = JSONArray()

        fun coverFrom(obj: JSONObject?): String {
            if (obj == null) return ""
            val urls = obj.optJSONArray("urls")
            val uri = obj.optString("uri", "")
            return if (urls != null && urls.length() > 0 && uri.isNotEmpty()) {
                urls.optString(0) + uri
            } else {
                val u = obj.optString("url", "")
                if (u.startsWith("http")) u else ""
            }
        }

        fun addPlaylist(pl: JSONObject, fallbackTitle: String = "") {
            val id = pl.optString("id", "").ifEmpty { pl.optString("playlist_id", "") }.trim()
            if (id.isEmpty() || !seenPl.add(id)) return
            var title = pl.optString("title", "").trim()
            if (title.isEmpty()) title = pl.optString("public_title", "").trim()
            if (title.isEmpty()) title = pl.optString("name", "").trim()
            if (title.isEmpty()) title = fallbackTitle.ifEmpty { "汽水歌单" }
            val coverObj = pl.optJSONObject("url_cover") ?: pl.optJSONObject("cover")
            val ownerObj = pl.optJSONObject("owner")
            val ownerId = if (ownerObj != null) {
                ownerObj.optString("id", "").ifEmpty { ownerObj.optString("uid", "") }
            } else {
                pl.optString("owner_id", "")
            }
            if (ownerObj != null) {
                val on = ownerObj.optString("nickname", "").trim()
                if (on.isNotEmpty() && (ownerId.isEmpty() || ownerId == uid)) {
                    if (nick.isEmpty()) nick = on
                    if (avatarUrl.isEmpty()) {
                        avatarUrl = coverFrom(ownerObj.optJSONObject("medium_avatar_url")).ifEmpty {
                            coverFrom(ownerObj.optJSONObject("thumb_avatar_url"))
                        }
                    }
                }
            }
            val isLiked = title.contains("我喜欢") || title.contains("我的喜欢") ||
                (ownerId == uid && title == "喜欢的音乐")
            plIsLikedMap[id] = isLiked
            val count = maxOf(pl.optLong("count_tracks", 0L).toInt(), 0)
            playlistsArr.put(
                JSONObject()
                    .put("id", id)
                    .put("title", title)
                    .put("count", count)
                    .put("coverUrl", coverFrom(coverObj))
                    .put("isLiked", isLiked)
                    .put("isCollected", pl.optBoolean("is_collected", false))
                    .put("ownerId", ownerId)
            )
        }

        // 有限深度扫描缓存 JSON 内的 track 对象，补全 trackMap（含 media / items / tracks 内嵌结构）
        fun scanTracks(node: Any?, depth: Int) {
            if (node == null || depth > 6 || trackMap.size >= 4000) return
            if (node is JSONObject) {
                val t = node.optJSONObject("track")
                if (t != null) {
                    val ct = compactQishuiTrack(t)
                    if (ct != null) {
                        val tid = ct.optString("id")
                        if (tid.isNotEmpty()) trackMap[tid] = ct
                    }
                } else if (node.has("artists") && node.has("name")) {
                    val ct = compactQishuiTrack(node)
                    if (ct != null) {
                        val tid = ct.optString("id")
                        if (tid.isNotEmpty() && !trackMap.containsKey(tid)) trackMap[tid] = ct
                    }
                }
                val keys = node.keys()
                while (keys.hasNext() && trackMap.size < 4000) {
                    val k = keys.next()
                    scanTracks(node.opt(k), depth + 1)
                }
            } else if (node is JSONArray) {
                val lim = minOf(node.length(), 200)
                for (i in 0 until lim) scanTracks(node.opt(i), depth + 1)
            }
        }

        var rpDb: SQLiteDatabase? = null
        var mcDb: SQLiteDatabase? = null
        var hisDb: SQLiteDatabase? = null
        var his0Db: SQLiteDatabase? = null
        try {
            if (File(rpPath).exists()) {
                try {
                    rpDb = SQLiteDatabase.openDatabase(rpPath, null, SQLiteDatabase.OPEN_READONLY)
                    runCatching {
                        rpDb.query("cached_play_source", arrayOf("playSourceJson", "playlistOrderList"), "type = ?", arrayOf("playlist"), null, null, "updateTime DESC").use { c ->
                            while (c.moveToNext()) {
                                val psj = c.getString(0) ?: continue
                                val pso = runCatching { JSONObject(psj) }.getOrNull() ?: continue
                                val pl = pso.optJSONObject("playlist") ?: pso
                                val olStr = c.getString(1)
                                val ids = mutableListOf<String>()
                                if (!olStr.isNullOrEmpty()) {
                                    runCatching {
                                        val ja = JSONArray(olStr)
                                        for (i in 0 until ja.length()) {
                                            val s = ja.optString(i, "").trim()
                                            if (s.isNotEmpty()) ids.add(s)
                                        }
                                    }
                                }
                                addPlaylist(pl)
                                val pid = pl.optString("id", "").ifEmpty { pl.optString("playlist_id", "") }.trim()
                                if (pid.isNotEmpty() && ids.isNotEmpty()) {
                                    plTrackIdsMap[pid] = ids
                                    // 把 playlistOrderList 顺序数合并进歌单 count
                                    for (pi in 0 until playlistsArr.length()) {
                                        val pjo = playlistsArr.optJSONObject(pi)
                                        if (pjo != null && pjo.optString("id") == pid) {
                                            pjo.put("count", maxOf(pjo.optInt("count", 0), ids.size))
                                        }
                                    }
                                }
                            }
                        }
                    }
                    runCatching {
                        rpDb.query("cached_playable", arrayOf("id", "playableJson"), null, null, null, null, null).use { c ->
                            while (c.moveToNext()) {
                                val pj = c.getString(1) ?: continue
                                val ct = extractTrackFromPlayableJson(pj) ?: continue
                                val tid = ct.optString("id")
                                if (tid.isNotEmpty()) trackMap[tid] = ct
                            }
                        }
                    }
                } catch (e: Exception) {
                    openErrors.put("rp:${e.message}")
                }
            }
            if (File(hisPath).exists() || File(his0Path).exists()) {
                try {
                    val hPaths = listOf(hisPath to 80, his0Path to 40)
                    for ((hp, limitN) in hPaths) {
                        if (!File(hp).exists()) continue
                        val hdb = SQLiteDatabase.openDatabase(hp, null, SQLiteDatabase.OPEN_READONLY)
                        if (hp == hisPath) hisDb = hdb else his0Db = hdb
                        hdb.query("history_playable", arrayOf("id", "playableJson"), null, null, null, null, "insertTimeStampMs DESC", "120").use { c ->
                            var addedThisDb = 0
                            while (c.moveToNext()) {
                                if (addedThisDb >= limitN || recentArr.length() >= 80) break
                                val pj = c.getString(1) ?: continue
                                val ct = extractTrackFromPlayableJson(pj) ?: continue
                                val tid = ct.optString("id")
                                if (tid.isNotEmpty()) {
                                    trackMap[tid] = ct
                                    if (seenRecent.add(tid)) {
                                        recentArr.put(ct)
                                        addedThisDb++
                                    }
                                }
                            }
                        }
                        hdb.close()
                        if (hp == hisPath) hisDb = null else his0Db = null
                    }
                } catch (e: Exception) {
                    openErrors.put("his:${e.message}")
                }
            }
            if (File(mcPath).exists()) {
                try {
                    mcDb = SQLiteDatabase.openDatabase(mcPath, null, SQLiteDatabase.OPEN_READONLY)
                    runCatching {
                        mcDb.query("media_collect_state", arrayOf("mediaId"), "isCollected = ?", arrayOf("1"), null, null, "updateTime DESC").use { c ->
                            while (c.moveToNext()) {
                                val mid = c.getString(0)?.trim().orEmpty()
                                if (mid.isNotEmpty()) likedIds.add(mid)
                            }
                        }
                    }
                } catch (e: Exception) {
                    openErrors.put("mc:${e.message}")
                }
            }

            // 解析 NetCache 官方缓存响应（歌单列表、昵称头像、喜欢预览）
            val ncFolder = File(ncDir)
            if (ncFolder.isDirectory) {
                val files = ncFolder.listFiles()?.filter { it.isFile && it.length() in 2..4_000_000L }?.take(80) ?: emptyList()
                for (f in files) {
                    runCatching {
                        val text = f.readText(Charsets.UTF_8).trimStart()
                        if (!text.startsWith("{")) return@runCatching
                        val jo = JSONObject(text)
                        if (jo.optInt("status_code", 0) != 0) return@runCatching
                        val pls = jo.optJSONArray("playlists")
                        if (pls != null) {
                            for (i in 0 until pls.length()) {
                                val pjo = pls.optJSONObject(i) ?: continue
                                addPlaylist(pjo)
                            }
                        }
                        val trs = jo.optJSONArray("tracks")
                        if (trs != null) {
                            for (i in 0 until trs.length()) {
                                val tobj = trs.optJSONObject(i) ?: continue
                                val ct = compactQishuiTrack(tobj)
                                if (ct != null) {
                                    val tid = ct.optString("id")
                                    if (tid.isNotEmpty()) {
                                        trackMap[tid] = ct
                                        extraLiked[tid] = ct
                                    }
                                }
                            }
                        }
                        scanTracks(jo, 0)
                    }
                }
            }
        } finally {
            runCatching { rpDb?.close() }
            runCatching { mcDb?.close() }
            runCatching { hisDb?.close() }
            runCatching { his0Db?.close() }
            for (p in listOf(rpPath, mcPath, hisPath, his0Path)) {
                for (suffix in listOf("", "-wal", "-shm")) {
                    runCatching { File(p + suffix).delete() }
                }
            }
            runCatching { File(ncDir).deleteRecursively() }
        }

        val likedArr = JSONArray()
        val likedSeen = mutableSetOf<String>()
        for (lid in likedIds) {
            val tObj = trackMap[lid] ?: continue
            if (likedSeen.add(lid)) likedArr.put(tObj)
        }
        // 若本地 collect 表为空，优先使用喜欢歌单的 playlistOrderList 映射曲目，再并入 NetCache 喜欢预览曲目
        if (likedArr.length() == 0) {
            val likedPlId = plIsLikedMap.entries.firstOrNull { it.value }?.key
            val orderIds = if (likedPlId != null) plTrackIdsMap[likedPlId].orEmpty() else emptyList()
            for (oid in orderIds) {
                val tObj = trackMap[oid] ?: continue
                if (likedSeen.add(oid)) likedArr.put(tObj)
            }
            for ((k, v) in extraLiked) {
                if (likedSeen.add(k)) likedArr.put(v)
            }
        }

        val playlistTracksObj = JSONObject()
        for ((pid, ids) in plTrackIdsMap) {
            val arr = JSONArray()
            val s = mutableSetOf<String>()
            for (tid in ids) {
                val tObj = trackMap[tid] ?: continue
                if (s.add(tid)) arr.put(tObj)
            }
            if (arr.length() > 0) playlistTracksObj.put(pid, arr)
        }

        // recent 重新按时间序从 trackMap 与 history 再收集一次（前面 scanTracks 可能覆盖 trackMap 引用但 id 一致）
        return JSONObject()
            .put("ok", true)
            .put("userId", uid)
            .put("nickname", nick)
            .put("avatarUrl", avatarUrl)
            .put("playlists", playlistsArr)
            .put("playlistTracks", playlistTracksObj)
            .put("likedTracks", likedArr)
            .put("localLikedTotal", maxOf(likedIds.size, likedArr.length()))
            .put("recentTracks", recentArr)
            .put("openErrors", openErrors)
            .toString()
    }

    private fun setAppLauncherIconInternal(rawPresetId: String): String {
        val aliasMap = linkedMapOf(
            "default" to "$packageName.LauncherIconDefault",
            "emerald" to "$packageName.LauncherIconEmerald",
            "obsidian" to "$packageName.LauncherIconObsidian",
            "sunset" to "$packageName.LauncherIconSunset",
            "pure_white" to "$packageName.LauncherIconPureWhite"
        )
        val targetId = if (aliasMap.containsKey(rawPresetId)) rawPresetId else "default"
        return try {
            val pm = applicationContext.packageManager
            val targetClass = aliasMap[targetId]!!
            pm.setComponentEnabledSetting(
                ComponentName(applicationContext, targetClass),
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                PackageManager.DONT_KILL_APP
            )
            for ((id, clsName) in aliasMap) {
                if (id == targetId) continue
                pm.setComponentEnabledSetting(
                    ComponentName(applicationContext, clsName),
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP
                )
            }
            JSONObject()
                .put("ok", true)
                .put("presetId", targetId)
                .put("message", "桌面图标已切换，返回桌面后稍候 1~3 秒自动刷新")
                .toString()
        } catch (e: Throwable) {
            JSONObject()
                .put("ok", false)
                .put("presetId", targetId)
                .put("message", "切换桌面图标失败：${e.message ?: e.javaClass.simpleName}")
                .toString()
        }
    }

    private fun pinCustomAppIconShortcutInternal(imagePath: String, rawLabel: String): String {
        val trimmedPath = imagePath.trim()
        if (trimmedPath.isEmpty()) {
            return JSONObject().put("ok", false).put("message", "请先选择一张自定义图标图片").toString()
        }
        val file = File(trimmedPath)
        if (!file.exists() || !file.isFile) {
            return JSONObject().put("ok", false).put("message", "所选图片文件不存在，请重新选择").toString()
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return JSONObject().put("ok", false).put("message", "当前系统版本低于 Android 8.0，暂不支持固定自定义图片桌面图标").toString()
        }
        return try {
            val shortcutManager = getSystemService(ShortcutManager::class.java)
            if (shortcutManager == null || !shortcutManager.isRequestPinShortcutSupported) {
                return JSONObject().put("ok", false).put("message", "当前系统桌面不支持固定自定义图标，请改用上方内置桌面图标切换").toString()
            }
            val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.absolutePath, opts)
            val maxDim = maxOf(opts.outWidth, opts.outHeight)
            val sample = if (maxDim > 512) maxOf(1, maxDim / 512) else 1
            val decoded = BitmapFactory.decodeFile(
                file.absolutePath,
                BitmapFactory.Options().apply { inSampleSize = sample }
            ) ?: return JSONObject().put("ok", false).put("message", "无法解码该图片，请换一张 PNG/JPG 图片重试").toString()

            val size = minOf(decoded.width, decoded.height)
            val left = (decoded.width - size) / 2
            val top = (decoded.height - size) / 2
            val square = Bitmap.createBitmap(decoded, left, top, size, size)
            val scaled = Bitmap.createScaledBitmap(square, 256, 256, true)
            if (square !== decoded && square !== scaled) square.recycle()
            if (decoded !== scaled) decoded.recycle()

            val label = rawLabel.trim().ifEmpty { "享乐" }.take(12)
            val launchIntent = Intent(applicationContext, MainActivity::class.java).apply {
                action = Intent.ACTION_MAIN
                addCategory(Intent.CATEGORY_LAUNCHER)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            }
            val icon = Icon.createWithAdaptiveBitmap(scaled)
            val shortcutId = "xiangyue_custom_icon_${System.currentTimeMillis()}"
            val info = ShortcutInfo.Builder(applicationContext, shortcutId)
                .setShortLabel(label)
                .setLongLabel(label)
                .setIcon(icon)
                .setIntent(launchIntent)
                .build()
            val requested = shortcutManager.requestPinShortcut(info, null)
            scaled.recycle()
            if (requested) {
                JSONObject()
                    .put("ok", true)
                    .put("message", "已向系统桌面发起创建「$label」快捷方式请求，请在弹窗中确认添加（若无弹窗请点「权限设置」开启桌面快捷方式权限）")
                    .toString()
            } else {
                JSONObject()
                    .put("ok", false)
                    .put("message", "系统桌面拒绝了创建快捷方式请求，请点击「权限设置」开启「桌面快捷方式」权限")
                    .toString()
            }
        } catch (e: Throwable) {
            JSONObject()
                .put("ok", false)
                .put("message", "创建桌面快捷方式失败：${e.message ?: e.javaClass.simpleName}")
                .toString()
        }
    }

    private fun openAppPermissionSettingsInternal(): String {
        return try {
            val miuiIntent = Intent("miui.intent.action.APP_PERM_EDITOR").apply {
                putExtra("extra_pkgname", packageName)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            val openedMiui = runCatching {
                startActivity(miuiIntent)
                true
            }.getOrDefault(false)
            if (!openedMiui) {
                val fallbackIntent = Intent(
                    android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.fromParts("package", packageName, null)
                ).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(fallbackIntent)
            }
            JSONObject()
                .put("ok", true)
                .put("message", "已打开系统权限设置页，请在权限管理中允许「桌面快捷方式」")
                .toString()
        } catch (e: Throwable) {
            JSONObject()
                .put("ok", false)
                .put("message", "无法打开系统权限设置页：${e.message ?: e.javaClass.simpleName}")
                .toString()
        }
    }

}
