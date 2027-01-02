package com.xiangyue.daoyan.music

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.min

/**
 * 《享乐》Audio Engine V2.0 原生 C++20 DSP 引擎 JNI 桥接管理器：
 * - 加载 libxiangyue_dsp.so（真 20 段 RBJ Biquad + 真偶次谐波饱和 + 真高频谐波激励 + 真 FIR IR 卷积 + 真峰值/相位/LUFS 计量）
 * - 支持 XiangYueAudioProcessor 通过 DirectByteBuffer 零拷贝实时处理解码 PCM 流
 * - 支持将 .irs / .wav 脉冲响应文件直接送入 C++ 卷积核引擎
 */
class NativeDspEngine {

    private val lock = Any()
    @Volatile
    private var nativeHandle: Long = 0L
    @Volatile
    private var dspBypass: Boolean = true
    @Volatile
    private var pcmHooked: Boolean = false
    @Volatile
    private var activeSampleRate: Int = 48000
    @Volatile
    private var configVersion: Int = 0
    @Volatile
    private var metersEnabled: Boolean = false

    private var irLoaded: Boolean = false
    private var irPath: String = ""
    private var irTaps: Int = 0
    private var irSampleRate: Int = 48000

    companion object {
        @Volatile
        private var libraryLoaded: Boolean = false

        init {
            libraryLoaded = try {
                System.loadLibrary("xiangyue_dsp")
                true
            } catch (_: Throwable) {
                false
            }
        }
    }

    private external fun nativeCreate(sampleRate: Float): Long
    private external fun nativeDestroy(handle: Long)
    private external fun nativeSetSampleRate(handle: Long, sampleRate: Float)
    private external fun nativeReset(handle: Long)
    private external fun nativeSetMetersEnabled(handle: Long, enabled: Boolean)
    private external fun nativeSetParams(
        handle: Long,
        gains20: FloatArray,
        preAmpDb: Float,
        tubeWarmth: Float,
        airExciter: Float,
        limiterCeilingDb: Float,
        limiterEnabled: Boolean,
        channelBalance: Float
    )
    private external fun nativeLoadImpulseResponse(
        handle: Long,
        leftIr: FloatArray,
        rightIr: FloatArray?,
        wetMix: Float
    ): Boolean
    private external fun nativeClearImpulseResponse(handle: Long)
    private external fun nativeProcessInterleaved(
        handle: Long,
        pcmBuffer: FloatArray,
        frameCount: Int,
        bypassDsp: Boolean
    )
    private external fun nativeProcessDirectBuffer(
        handle: Long,
        directFloatBuf: ByteBuffer,
        frameCount: Int,
        bypassDsp: Boolean
    )
    private external fun nativeGetMeters(handle: Long): FloatArray

    private fun ensureHandleLocked(sampleRate: Float = 48000f): Long {
        if (!libraryLoaded) return 0L
        if (nativeHandle == 0L) {
            nativeHandle = try {
                nativeCreate(sampleRate)
            } catch (_: Throwable) {
                0L
            }
            if (nativeHandle != 0L && metersEnabled) {
                try {
                    nativeSetMetersEnabled(nativeHandle, true)
                } catch (_: Throwable) {}
            }
        }
        return nativeHandle
    }

    fun isReady(): Boolean = synchronized(lock) {
        libraryLoaded && ensureHandleLocked() != 0L
    }

    fun isPcmHooked(): Boolean = pcmHooked

    fun isIrLoaded(): Boolean = synchronized(lock) { irLoaded }

    fun onPcmHookConfigured(sampleRate: Int) {
        pcmHooked = true
        activeSampleRate = sampleRate
        val h = if (nativeHandle != 0L) nativeHandle else synchronized(lock) { ensureHandleLocked(sampleRate.toFloat()) }
        if (h != 0L) {
            try {
                nativeSetSampleRate(h, sampleRate.toFloat())
            } catch (_: Throwable) {}
        }
    }

    fun setMetersEnabled(enabled: Boolean) {
        metersEnabled = enabled
        val h = nativeHandle
        if (h != 0L) {
            try {
                nativeSetMetersEnabled(h, enabled)
            } catch (_: Throwable) {}
        }
    }

    fun resetState() {
        val h = nativeHandle
        if (h != 0L) {
            try {
                nativeReset(h)
            } catch (_: Throwable) {}
        }
    }

    /**
     * 音频实时线程热路径（无 synchronized 锁，零拷贝直接处理 DirectByteBuffer）
     */
    fun processDirectFloatBuffer(directFloatBuf: ByteBuffer, frameCount: Int) {
        val h = nativeHandle
        if (h == 0L || frameCount <= 0) return
        nativeProcessDirectBuffer(h, directFloatBuf, frameCount, dspBypass)
    }

    fun updateConfigFromJson(configJson: String): Boolean {
        val h = if (nativeHandle != 0L) nativeHandle else synchronized(lock) { ensureHandleLocked(activeSampleRate.toFloat()) }
        if (h == 0L) return false
        return try {
            val json = JSONObject(configJson)
            val enabled = json.optBoolean("enabled", false)
            val bypass = json.optBoolean("bypass", false)
            val active = enabled && !bypass
            dspBypass = !active
            configVersion++

            val gains20 = FloatArray(20)
            val fineArr = json.optJSONArray("fineBandGains20")
            val bands10 = json.optJSONArray("bandGains")
            if (fineArr != null && fineArr.length() >= 20) {
                for (i in 0 until 20) {
                    gains20[i] = fineArr.optDouble(i, 0.0).toFloat().coerceIn(-12f, 12f)
                }
            } else if (bands10 != null && bands10.length() >= 10) {
                for (i in 0 until 20) {
                    val pos = i * 9f / 19f
                    val idx0 = pos.toInt().coerceIn(0, 9)
                    val idx1 = (idx0 + 1).coerceIn(0, 9)
                    val frac = pos - idx0
                    val v0 = bands10.optDouble(idx0, 0.0).toFloat()
                    val v1 = bands10.optDouble(idx1, 0.0).toFloat()
                    gains20[i] = (v0 + (v1 - v0) * frac).coerceIn(-12f, 12f)
                }
            }

            val compArr: JSONArray? = json.optJSONArray("acousticComp20")
            if (compArr != null && compArr.length() >= 20) {
                for (i in 0 until 20) {
                    gains20[i] = (gains20[i] + compArr.optDouble(i, 0.0).toFloat()).coerceIn(-16f, 16f)
                }
            }

            val eq20Hz = floatArrayOf(
                25f, 40f, 63f, 100f, 160f, 250f, 400f, 630f, 1000f, 1600f,
                2500f, 3500f, 5000f, 6300f, 8000f, 10000f, 12500f, 14500f, 16500f, 19000f
            )
            val bassNorm = (json.optInt("bassBoost", 0).coerceIn(0, 1000)) / 1000f
            val existingLow = maxOf(0f, (gains20[1] + gains20[2]) * 0.5f)
            val bassScale = 1f - (existingLow / 9.5f).coerceIn(0f, 0.68f)
            val loudNorm = (json.optInt("loudnessGainMb", 0).coerceIn(0, 1000)) / 1000f
            val vocalEnhance = json.optDouble("vocalEnhance", 0.0).toFloat().coerceIn(-1f, 1f)
            val toneTilt = json.optDouble("toneTilt", 0.0).toFloat().coerceIn(-1f, 1f)
            val deEsser = json.optDouble("deEsser", 0.0).toFloat().coerceIn(0f, 1f)
            val preAmpDb = json.optDouble("preAmpDb", 0.0).toFloat().coerceIn(-12f, 6f)
            val tubeWarmth = json.optDouble("tubeWarmth", 0.0).toFloat().coerceIn(0f, 1f)
            val airExciter = json.optDouble("airExciter", 0.0).toFloat().coerceIn(0f, 1f)

            for (i in 0 until 20) {
                val hz = eq20Hz[i]
                var v = gains20[i]
                if (bassNorm > 0.005f) {
                    v += when {
                        hz <= 45f -> 3.6f * bassNorm * bassScale
                        hz <= 80f -> 3.0f * bassNorm * bassScale
                        hz <= 140f -> 1.3f * bassNorm * bassScale
                        hz in 200f..300f -> -0.45f * bassNorm
                        else -> 0f
                    }
                }
                if (deEsser > 0.005f || airExciter > 0.005f) {
                    if (hz in 5500f..7200f) {
                        v -= (0.55f * airExciter + 1.35f * deEsser)
                    } else if (hz in 9500f..11999f) {
                        v += 1.0f * airExciter
                    } else if (hz >= 12000f) {
                        v += 2.1f * airExciter
                    }
                }
                if (loudNorm > 0.005f) {
                    if (hz <= 80f) v += 1.5f * loudNorm
                    else if (hz >= 10000f) v += 1.15f * loudNorm
                }
                v += when {
                    hz <= 120f -> -toneTilt * 2.1f
                    hz <= 480f -> -toneTilt * 1.05f - maxOf(0f, vocalEnhance) * 0.75f
                    hz <= 4200f -> vocalEnhance * 2.7f
                    else -> toneTilt * 2.2f + vocalEnhance * 0.45f
                }
                gains20[i] = v.coerceIn(-16f, 16f)
            }

            val limiterEnabled = json.optBoolean("limiterEnabled", true)
            val rawLimiterThresholdDb = json.optDouble("limiterThresholdDb", -2.0).toFloat().coerceIn(-6f, -0.5f)
            // 下游开启系统 Virtualizer(3D 声场) 或 PresetReverb(空间混响) 时，湿声叠加会抬高出轨峰值；
            // 提前压低 C++ 砖墙限幅天花板，确保经过下游 AudioTrack 叠加后仍不破音
            val rawVirtStrength = json.optInt("virtualizer", 0).coerceIn(0, 1000)
            val reverbPreset = json.optInt("reverbPreset", 0).coerceIn(0, 6)
            var auxCeilingMarginDb = 0f
            if (rawVirtStrength > 0) {
                auxCeilingMarginDb += (rawVirtStrength / 1000f) * 1.2f
            }
            if (reverbPreset > 0) {
                auxCeilingMarginDb += 1.5f
            }
            val effectiveLimiterThresholdDb = (rawLimiterThresholdDb - auxCeilingMarginDb).coerceIn(-6.5f, -0.5f)
            val channelBalance = json.optDouble("channelBalance", 0.0).toFloat().coerceIn(-1f, 1f)

            nativeSetParams(
                h,
                gains20,
                preAmpDb,
                tubeWarmth,
                airExciter,
                effectiveLimiterThresholdDb,
                limiterEnabled,
                channelBalance
            )
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun buildEngineStatusMap(sessionId: Int): Map<String, Any> {
        val active = !dspBypass
        return mapOf(
            "ok" to true,
            "sessionAttached" to (sessionId > 0 || pcmHooked),
            "engineReady" to (nativeHandle != 0L),
            "activeEffect" to active,
            "bypassMode" to if (active) "native_cpp20_active" else "native_cpp20_bypass",
            "spatializerActive" to false,
            "configVersion" to configVersion,
            "errorCode" to "",
            "errorMessage" to "",
            "eqBands" to 20
        )
    }

    fun getStatusMap(): Map<String, Any> = synchronized(lock) {
        val h = ensureHandleLocked()
        val meters = if (h != 0L) nativeGetMeters(h) else floatArrayOf(-96f, -96f, -96f, -70f, 1f, 0f)
        mapOf(
            "libraryLoaded" to libraryLoaded,
            "engineReady" to (h != 0L),
            "pcmHooked" to pcmHooked,
            "sampleRate" to activeSampleRate,
            "irLoaded" to irLoaded,
            "irPath" to irPath,
            "irTaps" to irTaps,
            "irSampleRate" to irSampleRate,
            "peakLDb" to meters[0].toDouble(),
            "peakRDb" to meters[1].toDouble(),
            "truePeakDbtp" to meters[2].toDouble(),
            "shortTermLufs" to meters[3].toDouble(),
            "stereoCorrelation" to meters[4].toDouble(),
            "limiterGrDb" to meters[5].toDouble()
        )
    }

    fun loadImpulseResponseFile(path: String, wetMix: Float = 0.55f): Map<String, Any> = synchronized(lock) {
        val h = ensureHandleLocked()
        if (h == 0L) {
            return mapOf("ok" to false, "error" to "原生 C++ DSP 引擎未加载")
        }
        val file = File(path)
        if (!file.exists() || !file.isFile) {
            return mapOf("ok" to false, "error" to "卷积核文件不存在")
        }
        return try {
            val bytes = file.readBytes()
            if (bytes.size < 44) {
                return mapOf("ok" to false, "error" to "WAV/IRS 文件头不完整")
            }
            val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            var audioFormat = 0
            var numChannels = 0
            var sampleRate = 48000
            var bitsPerSample = 16
            var dataOffset = -1
            var dataSize = 0

            var pos = 12
            while (pos + 8 <= bytes.size) {
                val id = String(bytes, pos, 4, Charsets.US_ASCII)
                val size = bb.getInt(pos + 4)
                val body = pos + 8
                if (id == "fmt " && body + 16 <= bytes.size) {
                    audioFormat = bb.getShort(body).toInt() and 0xFFFF
                    numChannels = bb.getShort(body + 2).toInt() and 0xFFFF
                    sampleRate = bb.getInt(body + 4)
                    bitsPerSample = bb.getShort(body + 14).toInt() and 0xFFFF
                } else if (id == "data") {
                    dataOffset = body
                    dataSize = min(size, bytes.size - body)
                    break
                }
                pos = body + size + (if (size % 2 != 0) 1 else 0)
            }
            if (dataOffset < 0 || numChannels < 1) {
                return mapOf("ok" to false, "error" to "未找到有效 PCM/Float 数据块")
            }
            val bytesPerSample = bitsPerSample / 8
            val frameBytes = bytesPerSample * numChannels
            if (frameBytes <= 0) return mapOf("ok" to false, "error" to "无效采样帧格式")
            val frames = min(dataSize / frameBytes, 4096)
            val left = FloatArray(frames)
            val right = if (numChannels >= 2) FloatArray(frames) else null

            fun readSample(off: Int): Float {
                return when {
                    audioFormat == 3 && bitsPerSample == 32 -> bb.getFloat(off)
                    bitsPerSample == 16 -> bb.getShort(off) / 32768f
                    bitsPerSample == 24 -> {
                        var v = (bytes[off].toInt() and 0xFF) or
                            ((bytes[off + 1].toInt() and 0xFF) shl 8) or
                            ((bytes[off + 2].toInt() and 0xFF) shl 16)
                        if ((v and 0x800000) != 0) v = v or -0x1000000
                        v / 8388608f
                    }
                    bitsPerSample == 32 -> bb.getInt(off) / 2147483648f
                    else -> ((bytes[off].toInt() and 0xFF) - 128) / 128f
                }
            }

            for (f in 0 until frames) {
                val base = dataOffset + f * frameBytes
                left[f] = readSample(base)
                if (right != null) right[f] = readSample(base + bytesPerSample)
            }

            val ok = nativeLoadImpulseResponse(h, left, right, wetMix)
            if (ok) {
                irLoaded = true
                irPath = path
                irTaps = frames
                irSampleRate = sampleRate
            }
            mapOf(
                "ok" to ok,
                "irTaps" to frames,
                "irSampleRate" to sampleRate,
                "channels" to numChannels
            )
        } catch (e: Throwable) {
            mapOf("ok" to false, "error" to (e.message ?: "加载卷积核失败"))
        }
    }

    fun clearImpulseResponse() = synchronized(lock) {
        if (nativeHandle != 0L) {
            try { nativeClearImpulseResponse(nativeHandle) } catch (_: Throwable) {}
        }
        irLoaded = false
        irPath = ""
        irTaps = 0
    }

    fun release() = synchronized(lock) {
        if (nativeHandle != 0L) {
            try { nativeDestroy(nativeHandle) } catch (_: Throwable) {}
            nativeHandle = 0L
        }
        pcmHooked = false
        irLoaded = false
        irPath = ""
        irTaps = 0
    }
}
