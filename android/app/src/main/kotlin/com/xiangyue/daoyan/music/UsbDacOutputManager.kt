package com.xiangyue.daoyan.music

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioMixerAttributes
import android.os.Build
import android.os.Handler
import android.util.Log
import com.ryanheise.just_audio.JustAudioPcmHook
import kotlin.math.abs

/**
 * 《享乐》真实 USB DAC 独占 / 高解析直通输出引擎：
 * 1. 双层硬件枚举：结合 AudioManager.getDevices(GET_DEVICES_OUTPUTS) 与 UsbManager 识别外置 USB 音频解码耳放；
 * 2. 只读 UAC 描述符解析：获得 USB 权限后读取 rawDescriptors 解析 UAC1/UAC2 支持的位深与采样率（不抢占内核 snd-usb-audio 驱动）；
 * 3. Android 14+ (API 34+) 官方 Bit-Perfect 独占模式：调用 AudioManager.getSupportedMixerAttributes / setPreferredMixerAttributes
 *    锁定 MIXER_BEHAVIOR_BIT_PERFECT，真正绕过系统 AudioFlinger SRC 重采样；
 * 4. Android 8–13 兼容高解析直连：通过 ExoPlayer.setPreferredAudioDevice 定向路由外置 DAC + Float/高解析 PCM 直通；
 * 5. 热插拔实时监听：自动检测插拔、切换输出路由，拔出时回调 Flutter 自动暂停防止外放突然出声。
 */
class UsbDacOutputManager(
    context: Context,
    private val mainHandler: Handler
) {
    companion object {
        private const val TAG = "XiangYueUsbDac"
        private const val ACTION_USB_PERMISSION = "com.xiangyue.daoyan.music.USB_DAC_PERMISSION"
        private const val USB_DESC_TYPE_CS_INTERFACE = 0x24
        private const val UAC_AS_FORMAT_TYPE = 0x02
    }

    data class UacDescriptorInfo(
        val uacVersion: String,
        val bitDepths: List<Int>,
        val sampleRates: List<Int>
    )

    data class UsbDacDeviceSnapshot(
        val id: String,
        val audioDeviceId: Int,
        val productName: String,
        val deviceTypeLabel: String,
        val vendorId: Int,
        val productId: Int,
        val usbDeviceId: Int,
        val hasUsbPermission: Boolean,
        val uacVersion: String,
        val supportedSampleRates: List<Int>,
        val supportedBitDepths: List<Int>,
        val supportsBitPerfect: Boolean,
        val audioDeviceInfo: AudioDeviceInfo?
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "id" to id,
            "audioDeviceId" to audioDeviceId,
            "productName" to productName,
            "deviceTypeLabel" to deviceTypeLabel,
            "vendorId" to vendorId,
            "productId" to productId,
            "usbDeviceId" to usbDeviceId,
            "hasUsbPermission" to hasUsbPermission,
            "uacVersion" to uacVersion,
            "supportedSampleRates" to supportedSampleRates,
            "supportedBitDepths" to supportedBitDepths,
            "supportsBitPerfect" to supportsBitPerfect
        )
    }

    private val appContext = context.applicationContext
    private val audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val usbManager = appContext.getSystemService(Context.USB_SERVICE) as? UsbManager
    private val lock = Any()

    @Volatile
    var onStateChanged: ((Map<String, Any?>) -> Unit)? = null

    private var enabled: Boolean = true
    private var bypassDsp: Boolean = true
    private var sampleRateMode: String = "adaptive"
    private var preferredDeviceId: String? = null

    private var currentTrackSampleRate: Int = 0
    private var currentTrackBitDepth: Int = 0

    private var connectedDevices: List<UsbDacDeviceSnapshot> = emptyList()
    private var activeDevice: UsbDacDeviceSnapshot? = null
    private var lastAppliedMixerDevice: AudioDeviceInfo? = null
    private var bitPerfectActive: Boolean = false
    private var activeMode: String = "standby"
    private var activeSampleRate: Int = 0
    private var activeBitDepth: Int = 0
    private var lastStatusMessage: String = "未检测到外置 USB DAC"
    private var initialized: Boolean = false

    private val mediaAudioAttributes: AudioAttributes by lazy {
        AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
            .build()
    }

    private val audioDeviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
            if (addedDevices?.any { isUsbOutputDevice(it) } == true) {
                refreshAndApply(event = "usb_dac_attached")
            }
        }

        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
            if (removedDevices?.any { isUsbOutputDevice(it) } == true) {
                val hadActive = synchronized(lock) { activeDevice != null }
                refreshAndApply(event = if (hadActive) "usb_dac_unplugged" else "usb_dac_removed")
            }
        }
    }

    private val usbReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                UsbManager.ACTION_USB_DEVICE_ATTACHED -> {
                    mainHandler.postDelayed({ refreshAndApply(event = "usb_dac_attached") }, 450L)
                }
                UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                    val hadActive = synchronized(lock) { activeDevice != null }
                    refreshAndApply(event = if (hadActive) "usb_dac_unplugged" else "usb_dac_removed")
                }
                ACTION_USB_PERMISSION -> {
                    val granted = intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
                    Log.i(TAG, "USB DAC permission result granted=$granted")
                    refreshAndApply(event = if (granted) "usb_permission_granted" else "usb_permission_denied")
                }
            }
        }
    }

    fun init() {
        synchronized(lock) {
            if (initialized) return
            initialized = true
        }
        try {
            audioManager.registerAudioDeviceCallback(audioDeviceCallback, mainHandler)
        } catch (t: Throwable) {
            Log.w(TAG, "registerAudioDeviceCallback failed: ${t.message}")
        }
        try {
            val filter = IntentFilter().apply {
                addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
                addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
                addAction(ACTION_USB_PERMISSION)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                appContext.registerReceiver(usbReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("DEPRECATION")
                appContext.registerReceiver(usbReceiver, filter)
            }
        } catch (t: Throwable) {
            Log.w(TAG, "registerReceiver failed: ${t.message}")
        }
        JustAudioPcmHook.setAudioFormatListener { sampleRate, _, pcmEncoding ->
            onTrackAudioFormatChanged(sampleRate, pcmEncoding)
        }
        val state = refreshAndApply(event = "init")
        Log.i(
            TAG,
            "Initialized UsbDacOutputManager: api=${Build.VERSION.SDK_INT}, " +
                "mode=${state["activeMode"]}, devices=${(state["devices"] as? List<*>)?.size ?: 0}, " +
                "msg=${state["statusMessage"]}"
        )
    }

    fun release() {
        synchronized(lock) {
            if (!initialized) return
            initialized = false
        }
        JustAudioPcmHook.setAudioFormatListener(null)
        try {
            audioManager.unregisterAudioDeviceCallback(audioDeviceCallback)
        } catch (_: Throwable) {}
        try {
            appContext.unregisterReceiver(usbReceiver)
        } catch (_: Throwable) {}
        clearExclusiveRoutingLockedSafe()
    }

    fun configure(
        enabled: Boolean,
        bypassDsp: Boolean,
        sampleRateMode: String,
        preferredDeviceId: String?
    ): Map<String, Any?> {
        synchronized(lock) {
            this.enabled = enabled
            this.bypassDsp = bypassDsp
            this.sampleRateMode = sampleRateMode.ifBlank { "adaptive" }
            if (!preferredDeviceId.isNullOrBlank()) {
                this.preferredDeviceId = preferredDeviceId
            } else if (preferredDeviceId == "") {
                this.preferredDeviceId = null
            }
        }
        return refreshAndApply(event = "configured")
    }

    fun selectDevice(deviceId: String?): Map<String, Any?> {
        synchronized(lock) {
            this.preferredDeviceId = deviceId?.takeIf { it.isNotBlank() }
        }
        return refreshAndApply(event = "device_selected")
    }

    fun requestUsbPermission(targetUsbDeviceId: Int?): Map<String, Any?> {
        val mgr = usbManager
            ?: return buildStateMap(event = "usb_host_unavailable", overrideMessage = "当前设备不支持 USB Host 接口")
        val audioUsbDevices = mgr.deviceList.values.filter { isUsbAudioHardwareDevice(it) }
        val target = (if (targetUsbDeviceId != null && targetUsbDeviceId > 0) {
            audioUsbDevices.firstOrNull { it.deviceId == targetUsbDeviceId }
        } else null) ?: audioUsbDevices.firstOrNull()

        if (target == null) {
            return buildStateMap(event = "usb_device_not_found", overrideMessage = "未检测到可授权的外置 USB 音频设备")
        }
        if (mgr.hasPermission(target)) {
            return refreshAndApply(event = "usb_permission_granted")
        }
        return try {
            val permIntent = Intent(ACTION_USB_PERMISSION).setPackage(appContext.packageName)
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            val pi = PendingIntent.getBroadcast(appContext, 20279, permIntent, flags)
            mgr.requestPermission(target, pi)
            buildStateMap(event = "usb_permission_requested", overrideMessage = "已发起 USB 硬件访问授权，请在系统弹窗中点击允许")
        } catch (t: Throwable) {
            Log.w(TAG, "requestUsbPermission failed: ${t.message}")
            buildStateMap(event = "usb_permission_error", overrideMessage = "请求 USB 权限失败：${t.message ?: t.javaClass.simpleName}")
        }
    }

    fun getState(): Map<String, Any?> = synchronized(lock) { buildStateMapLocked(event = "query") }

    fun rescan(): Map<String, Any?> = refreshAndApply(event = "rescan")

    private fun onTrackAudioFormatChanged(sampleRate: Int, pcmEncoding: Int) {
        if (sampleRate <= 0) return
        val bitDepth = encodingToBitDepth(pcmEncoding)
        val shouldReapply = synchronized(lock) {
            val changed = (sampleRate != currentTrackSampleRate) || (bitDepth != currentTrackBitDepth)
            currentTrackSampleRate = sampleRate
            if (bitDepth > 0) currentTrackBitDepth = bitDepth
            changed && enabled && activeDevice != null && sampleRateMode == "adaptive"
        }
        if (shouldReapply) {
            mainHandler.post { refreshAndApply(event = "track_format_changed") }
        }
    }

    private fun refreshAndApply(event: String): Map<String, Any?> {
        val scanned = scanConnectedUsbDacs()
        val snapshot: Map<String, Any?>
        synchronized(lock) {
            connectedDevices = scanned
            val selected = selectTargetDeviceLocked(scanned)
            activeDevice = selected
            applyRoutingLocked(selected)
            snapshot = buildStateMapLocked(event = event)
        }
        notifyFlutter(snapshot)
        return snapshot
    }

    private fun selectTargetDeviceLocked(devices: List<UsbDacDeviceSnapshot>): UsbDacDeviceSnapshot? {
        if (devices.isEmpty()) return null
        val pref = preferredDeviceId
        if (!pref.isNullOrBlank()) {
            devices.firstOrNull { it.id == pref }?.let { return it }
        }
        return devices.firstOrNull { it.supportsBitPerfect } ?: devices.first()
    }

    private fun applyRoutingLocked(target: UsbDacDeviceSnapshot?) {
        if (!enabled) {
            clearExclusiveRoutingLocked()
            activeMode = "disabled"
            activeSampleRate = 0
            activeBitDepth = 0
            lastStatusMessage = if (target != null) {
                "已检测到 ${target.productName}，当前使用系统默认音频混音输出"
            } else {
                "已关闭 USB DAC 独占源码直通"
            }
            return
        }

        if (target == null || target.audioDeviceInfo == null) {
            clearExclusiveRoutingLocked()
            activeMode = "standby"
            activeSampleRate = 0
            activeBitDepth = 0
            lastStatusMessage = "等待接入外置 USB DAC / 小尾巴解码耳放"
            return
        }

        val audioDev = target.audioDeviceInfo
        JustAudioPcmHook.setPreferredAudioDevice(audioDev)
        JustAudioPcmHook.setEnableFloatOutput(true)
        JustAudioPcmHook.setUsbBitPerfectPassthrough(bypassDsp)

        var lockedBitPerfect = false
        var chosenRate = pickTargetSampleRate(target.supportedSampleRates)
        var chosenDepth = target.supportedBitDepths.maxOrNull() ?: 24

        if (Build.VERSION.SDK_INT >= 34) {
            val bpResult = tryApplyBitPerfectMixerAttributesApi34(audioDev, target.supportedSampleRates)
            if (bpResult != null) {
                lockedBitPerfect = true
                chosenRate = bpResult.first
                chosenDepth = bpResult.second
                lastAppliedMixerDevice = audioDev
            } else {
                clearPreviousMixerAttributesApi34()
            }
        }

        bitPerfectActive = lockedBitPerfect
        activeSampleRate = chosenRate
        activeBitDepth = chosenDepth
        if (lockedBitPerfect) {
            activeMode = "bit_perfect"
            lastStatusMessage = "已锁定 Android Bit-Perfect 独占直通 · ${formatRate(chosenRate)} / ${chosenDepth}-bit"
        } else {
            activeMode = "direct_usb"
            val apiNote = if (Build.VERSION.SDK_INT >= 34) {
                "设备未开放 Bit-Perfect 混音属性，已启用 USB 高解析直连"
            } else {
                "已定向路由至外置 USB DAC（高解析 PCM 直连）"
            }
            lastStatusMessage = if (chosenRate > 0) {
                "$apiNote · ${formatRate(chosenRate)} / ${chosenDepth}-bit"
            } else {
                apiNote
            }
        }
    }

    private fun clearExclusiveRoutingLockedSafe() {
        synchronized(lock) {
            clearExclusiveRoutingLocked()
        }
    }

    private fun clearExclusiveRoutingLocked() {
        clearPreviousMixerAttributesApi34()
        bitPerfectActive = false
        JustAudioPcmHook.setPreferredAudioDevice(null)
        JustAudioPcmHook.setUsbBitPerfectPassthrough(false)
        JustAudioPcmHook.setEnableFloatOutput(false)
    }

    private fun clearPreviousMixerAttributesApi34() {
        if (Build.VERSION.SDK_INT < 34) return
        val prev = lastAppliedMixerDevice ?: return
        try {
            audioManager.clearPreferredMixerAttributes(mediaAudioAttributes, prev)
        } catch (t: Throwable) {
            Log.w(TAG, "clearPreferredMixerAttributes failed: ${t.message}")
        } finally {
            lastAppliedMixerDevice = null
        }
    }

    private fun tryApplyBitPerfectMixerAttributesApi34(
        device: AudioDeviceInfo,
        fallbackRates: List<Int>
    ): Pair<Int, Int>? {
        if (Build.VERSION.SDK_INT < 34) return null
        return try {
            val supported = audioManager.getSupportedMixerAttributes(device)
            val bpCandidates = supported.filter {
                it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT
            }
            if (bpCandidates.isEmpty()) return null

            val candidateRates = bpCandidates.mapNotNull { it.format.sampleRate.takeIf { r -> r > 0 } }.distinct()
            val desiredRate = pickTargetSampleRate(if (candidateRates.isNotEmpty()) candidateRates else fallbackRates)

            val best = bpCandidates.sortedWith(
                compareBy<AudioMixerAttributes>(
                    { abs(it.format.sampleRate - desiredRate) },
                    { -encodingPriority(it.format.encoding) }
                )
            ).firstOrNull() ?: return null

            clearPreviousMixerAttributesApi34()
            val applied = audioManager.setPreferredMixerAttributes(mediaAudioAttributes, device, best)
            if (!applied) {
                Log.w(TAG, "setPreferredMixerAttributes returned false for ${device.productName}")
                return null
            }
            val rate = best.format.sampleRate.takeIf { it > 0 } ?: desiredRate
            val depth = encodingToBitDepth(best.format.encoding).takeIf { it > 0 } ?: 24
            Log.i(TAG, "Activated Bit-Perfect on ${device.productName}: ${rate}Hz / ${depth}-bit")
            Pair(rate, depth)
        } catch (t: Throwable) {
            Log.w(TAG, "tryApplyBitPerfectMixerAttributesApi34 failed: ${t.message}")
            null
        }
    }

    private fun pickTargetSampleRate(supportedRates: List<Int>): Int {
        val valid = supportedRates.filter { it > 0 }.distinct().sorted()
        val desired = when (sampleRateMode) {
            "hz48" -> 48000
            "hz96" -> 96000
            "hz192" -> 192000
            else -> if (currentTrackSampleRate > 0) currentTrackSampleRate else 48000
        }
        if (valid.isEmpty()) return desired
        if (valid.contains(desired)) return desired
        return valid.minByOrNull { abs(it - desired) } ?: valid.last()
    }

    private fun scanConnectedUsbDacs(): List<UsbDacDeviceSnapshot> {
        val outputs = try {
            audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                .filter { isUsbOutputDevice(it) }
        } catch (t: Throwable) {
            Log.w(TAG, "getDevices failed: ${t.message}")
            emptyList()
        }

        val usbDevices = try {
            usbManager?.deviceList?.values?.filter { isUsbAudioHardwareDevice(it) } ?: emptyList()
        } catch (_: Throwable) {
            emptyList()
        }

        val usedUsbIds = mutableSetOf<Int>()
        val results = mutableListOf<UsbDacDeviceSnapshot>()

        for (audioDev in outputs) {
            val matchedUsb = matchUsbDevice(audioDev, usbDevices, usedUsbIds)
            if (matchedUsb != null) {
                usedUsbIds.add(matchedUsb.deviceId)
            }
            val hasPerm = matchedUsb != null && (usbManager?.hasPermission(matchedUsb) == true)
            val uacInfo = if (matchedUsb != null && hasPerm) {
                parseUacDescriptorsReadOnly(matchedUsb)
            } else {
                null
            }

            val audioRates = audioDev.sampleRates.filter { it > 0 }.toList()
            val audioDepths = audioDev.encodings.map { encodingToBitDepth(it) }.filter { it > 0 }
            val mergedRates = ((uacInfo?.sampleRates ?: emptyList()) + audioRates)
                .filter { it > 0 }
                .distinct()
                .sorted()
            val mergedDepths = ((uacInfo?.bitDepths ?: emptyList()) + audioDepths)
                .filter { it > 0 }
                .distinct()
                .sorted()

            val supportsBp = if (Build.VERSION.SDK_INT >= 34) {
                runCatching {
                    audioManager.getSupportedMixerAttributes(audioDev)
                        .any { it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT }
                }.getOrDefault(false)
            } else {
                false
            }

            val rawName = (matchedUsb?.productName?.takeIf { it.isNotBlank() }
                ?: audioDev.productName?.toString()?.takeIf { it.isNotBlank() }
                ?: "USB Audio DAC").trim()

            val devId = if (matchedUsb != null) {
                "usb_${matchedUsb.vendorId}_${matchedUsb.productId}_${audioDev.id}"
            } else {
                "audio_${audioDev.id}"
            }

            results.add(
                UsbDacDeviceSnapshot(
                    id = devId,
                    audioDeviceId = audioDev.id,
                    productName = rawName,
                    deviceTypeLabel = usbDeviceTypeLabel(audioDev.type),
                    vendorId = matchedUsb?.vendorId ?: 0,
                    productId = matchedUsb?.productId ?: 0,
                    usbDeviceId = matchedUsb?.deviceId ?: -1,
                    hasUsbPermission = hasPerm,
                    uacVersion = uacInfo?.uacVersion ?: if (matchedUsb != null) "UAC" else "USB Audio",
                    supportedSampleRates = if (mergedRates.isNotEmpty()) mergedRates else listOf(44100, 48000),
                    supportedBitDepths = if (mergedDepths.isNotEmpty()) mergedDepths else listOf(16, 24),
                    supportsBitPerfect = supportsBp,
                    audioDeviceInfo = audioDev
                )
            )
        }

        return results
    }

    private fun matchUsbDevice(
        audioDev: AudioDeviceInfo,
        usbDevices: List<UsbDevice>,
        usedUsbIds: Set<Int>
    ): UsbDevice? {
        val candidates = usbDevices.filter { it.deviceId !in usedUsbIds }
        if (candidates.isEmpty()) return null
        val audioName = audioDev.productName?.toString()?.trim()?.lowercase() ?: ""
        if (audioName.isNotEmpty()) {
            candidates.firstOrNull { usb ->
                val usbName = usb.productName?.trim()?.lowercase() ?: ""
                usbName.isNotEmpty() && (audioName.contains(usbName) || usbName.contains(audioName))
            }?.let { return it }
        }
        return candidates.first()
    }

    private fun parseUacDescriptorsReadOnly(device: UsbDevice): UacDescriptorInfo? {
        val mgr = usbManager ?: return null
        val conn = try {
            mgr.openDevice(device)
        } catch (_: Throwable) {
            null
        } ?: return null

        return try {
            val raw = conn.rawDescriptors ?: return null
            val bitDepths = linkedSetOf<Int>()
            val sampleRates = linkedSetOf<Int>()
            var uacVersion = "UAC 1.0"

            var idx = 0
            while (idx + 2 <= raw.size) {
                val len = raw[idx].toInt() and 0xFF
                if (len < 2 || idx + len > raw.size) break
                val descType = raw[idx + 1].toInt() and 0xFF
                if (descType == USB_DESC_TYPE_CS_INTERFACE && len >= 4) {
                    val subType = raw[idx + 2].toInt() and 0xFF
                    if (subType == 0x01 && len >= 5) {
                        val bcdLow = raw[idx + 3].toInt() and 0xFF
                        val bcdHigh = raw[idx + 4].toInt() and 0xFF
                        if (bcdHigh >= 0x02) {
                            uacVersion = "UAC 2.0"
                        } else if (bcdHigh == 0x01 && bcdLow == 0x00) {
                            uacVersion = "UAC 1.0"
                        }
                    } else if (subType == UAC_AS_FORMAT_TYPE && len >= 6) {
                        val formatType = raw[idx + 3].toInt() and 0xFF
                        if (formatType == 1) {
                            if (len == 6) {
                                uacVersion = "UAC 2.0"
                                val bits = raw[idx + 5].toInt() and 0xFF
                                if (bits in listOf(16, 24, 32)) bitDepths.add(bits)
                            } else if (len >= 8) {
                                val bits = raw[idx + 6].toInt() and 0xFF
                                if (bits in listOf(16, 24, 32)) bitDepths.add(bits)
                                val freqType = raw[idx + 7].toInt() and 0xFF
                                if (freqType == 0 && len >= 14) {
                                    val minFreq = readUint24Le(raw, idx + 8)
                                    val maxFreq = readUint24Le(raw, idx + 11)
                                    for (std in listOf(44100, 48000, 88200, 96000, 176400, 192000, 384000)) {
                                        if (std in minFreq..maxFreq) sampleRates.add(std)
                                    }
                                } else if (freqType > 0) {
                                    var fPos = idx + 8
                                    for (i in 0 until freqType) {
                                        if (fPos + 3 > idx + len) break
                                        val sr = readUint24Le(raw, fPos)
                                        if (sr in 8000..768000) sampleRates.add(sr)
                                        fPos += 3
                                    }
                                }
                            }
                        }
                    }
                }
                idx += len
            }

            UacDescriptorInfo(
                uacVersion = uacVersion,
                bitDepths = bitDepths.sorted(),
                sampleRates = sampleRates.sorted()
            )
        } catch (t: Throwable) {
            Log.w(TAG, "parseUacDescriptorsReadOnly failed: ${t.message}")
            null
        } finally {
            try {
                conn.close()
            } catch (_: Throwable) {}
        }
    }

    private fun readUint24Le(buf: ByteArray, offset: Int): Int {
        val b0 = buf[offset].toInt() and 0xFF
        val b1 = buf[offset + 1].toInt() and 0xFF
        val b2 = buf[offset + 2].toInt() and 0xFF
        return b0 or (b1 shl 8) or (b2 shl 16)
    }

    private fun isUsbOutputDevice(device: AudioDeviceInfo): Boolean {
        if (!device.isSink) return false
        return device.type == AudioDeviceInfo.TYPE_USB_DEVICE ||
            device.type == AudioDeviceInfo.TYPE_USB_HEADSET ||
            device.type == AudioDeviceInfo.TYPE_USB_ACCESSORY
    }

    private fun isUsbAudioHardwareDevice(device: UsbDevice): Boolean {
        if (device.deviceClass == UsbConstants.USB_CLASS_AUDIO) return true
        for (i in 0 until device.interfaceCount) {
            if (device.getInterface(i).interfaceClass == UsbConstants.USB_CLASS_AUDIO) {
                return true
            }
        }
        return false
    }

    private fun usbDeviceTypeLabel(type: Int): String = when (type) {
        AudioDeviceInfo.TYPE_USB_HEADSET -> "USB-C 解码耳放 / 耳机"
        AudioDeviceInfo.TYPE_USB_DEVICE -> "USB 外置解码器 (DAC)"
        AudioDeviceInfo.TYPE_USB_ACCESSORY -> "USB 音频配件"
        else -> "USB 音频设备"
    }

    private fun encodingToBitDepth(encoding: Int): Int = when (encoding) {
        AudioFormat.ENCODING_PCM_16BIT -> 16
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> 24
        AudioFormat.ENCODING_PCM_32BIT, AudioFormat.ENCODING_PCM_FLOAT -> 32
        else -> 0
    }

    private fun encodingPriority(encoding: Int): Int = when (encoding) {
        AudioFormat.ENCODING_PCM_32BIT -> 4
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> 3
        AudioFormat.ENCODING_PCM_FLOAT -> 2
        AudioFormat.ENCODING_PCM_16BIT -> 1
        else -> 0
    }

    private fun formatRate(rateHz: Int): String {
        if (rateHz <= 0) return "--"
        val khz = rateHz / 1000.0
        return if (rateHz % 1000 == 0) "${rateHz / 1000} kHz" else String.format("%.1f kHz", khz)
    }

    private fun buildStateMap(event: String, overrideMessage: String? = null): Map<String, Any?> =
        synchronized(lock) { buildStateMapLocked(event, overrideMessage) }

    private fun buildStateMapLocked(event: String, overrideMessage: String? = null): Map<String, Any?> {
        val active = activeDevice
        return mapOf(
            "event" to event,
            "apiLevel" to Build.VERSION.SDK_INT,
            "supportsAndroidBitPerfect" to (Build.VERSION.SDK_INT >= 34),
            "enabled" to enabled,
            "bypassDsp" to bypassDsp,
            "sampleRateMode" to sampleRateMode,
            "hasConnectedDac" to connectedDevices.isNotEmpty(),
            "bitPerfectActive" to bitPerfectActive,
            "activeMode" to activeMode,
            "activeSampleRate" to activeSampleRate,
            "activeBitDepth" to activeBitDepth,
            "currentTrackSampleRate" to currentTrackSampleRate,
            "statusMessage" to (overrideMessage ?: lastStatusMessage),
            "activeDevice" to active?.toMap(),
            "devices" to connectedDevices.map { it.toMap() }
        )
    }

    private fun notifyFlutter(payload: Map<String, Any?>) {
        val cb = onStateChanged ?: return
        mainHandler.post {
            try {
                cb(payload)
            } catch (_: Throwable) {}
        }
    }
}
