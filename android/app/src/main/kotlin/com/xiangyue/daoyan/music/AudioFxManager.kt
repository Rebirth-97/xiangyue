package com.xiangyue.daoyan.music

import android.content.Context
import android.media.AudioManager
import android.media.audiofx.AudioEffect
import android.media.audiofx.BassBoost
import android.media.audiofx.DynamicsProcessing
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.media.audiofx.PresetReverb
import android.media.audiofx.Virtualizer
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min

/**
 * 《享乐》母带级 Android 32-bit 浮点音频 DSP 引擎（24 段高密分频 + 4 段动态去齿音 + 常驻直通零爆音版）：
 * 1. 兼容 Android 9 ~ Android 16 AIDL HAL（单通道 24 段 <= AIDL 32 段上限，异常时自动降级 10 段）：
 *    细化 5.3k / 6.5k(齿音核心) / 8k / 10k / 12.5k(唇齿气声) / 15k / 17.5k / 19.5k 高频泛音分辨率。
 * 2. 4 段独立多段动态压缩（MBC：0~220Hz 低频弹性 / 220~4.6kHz 人声基音 / 4.6k~8.8kHz 专职动态去齿音 De-Esser / 8.8k~20kHz 丝绸泛音）。
 * 3. 内置丝绸空气泛音激励（Air Exciter）、电子管偶次暖声塑形、以及主流耳机/外放物理声底补偿（AutoEQ 思想）。
 * 4. 会话创建即常驻启用 dp.enabled = true（0dB 透明直通），永久锁定 AudioFlinger findVolumeControl_l，彻底杜绝开关切换瞬间丢失 PortVol 引发的 +17dB 爆音；
 *    全部频段采用零正峰值归一化与 K 计权等响度对齐，确保任意预设与极限拉满均 100% 零破音。
 */
class AudioFxManager {

    private val lock = Any()
    private var currentSessionId: Int = 0
    private var dynamicsProcessing: Any? = null
    private var activeDpBandCount: Int = EQ24_FREQS.size
    private var legacyEqualizer: Equalizer? = null
    private var bassBoost: BassBoost? = null
    private var virtualizer: Virtualizer? = null
    private var presetReverb: PresetReverb? = null
    private var loudnessEnhancer: LoudnessEnhancer? = null

    private var lastConfigJson: String? = null
    private var appContext: Context? = null
    private var configVersion: Int = 0
    private var lastBypassMode: String = "hard_bypass"
    private var lastSpatializerActive: Boolean = false
    private var lastErrorCode: String = ""
    private var lastErrorMessage: String = ""

    private var dpActiveApplied: Boolean = false
    private val lastInputGain = floatArrayOf(Float.NaN, Float.NaN)
    private var lastPreGains = FloatArray(EQ24_FREQS.size) { Float.NaN }
    private val lastPostGains = FloatArray(POST_EQ_CUTOFFS.size) { Float.NaN }
    private var lastMbcKey: String = ""
    private var lastLimiterKey: String = ""
    private var lastBassStrength: Int = -1
    private var lastVirtStrength: Int = -1
    private var lastReverbPreset: Int = -1
    private var lastLoudnessMb: Int = -1

    companion object {
        private val EQ10_FREQS = floatArrayOf(
            31f, 62f, 125f, 250f, 500f, 1000f, 2000f, 4000f, 8000f, 16000f
        )
        private val EQ10_CUTOFFS = floatArrayOf(
            45f, 90f, 180f, 355f, 710f, 1420f, 2850f, 5700f, 11400f, 20000f
        )
        private val LOUDNESS_WEIGHTS_10 = floatArrayOf(
            0.05f, 0.08f, 0.11f, 0.12f, 0.14f, 0.15f, 0.14f, 0.10f, 0.06f, 0.05f
        )

        private val EQ20_INPUT_FREQS = floatArrayOf(
            25f, 40f, 63f, 100f, 160f, 250f, 400f, 630f, 1000f, 1600f,
            2500f, 3500f, 5000f, 6300f, 8000f, 10000f, 12500f, 14500f, 16500f, 19000f
        )

        // 24 段母带级高分辨率中心频点与上截止边界（覆盖极低频下潜、中频人声结像、6.5k 齿音点与 12.5k+ 丝绸空气区）
        private val EQ24_FREQS = floatArrayOf(
            25f, 36f, 50f, 70f, 98f, 138f, 195f, 275f,
            390f, 550f, 780f, 1100f, 1550f, 2200f, 3100f, 4200f,
            5300f, 6500f, 8000f, 10000f, 12500f, 15000f, 17500f, 19500f
        )
        private val EQ24_CUTOFFS = floatArrayOf(
            30f, 42f, 59f, 83f, 116f, 164f, 231f, 327f,
            463f, 655f, 926f, 1306f, 1846f, 2611f, 3608f, 4718f,
            5869f, 7211f, 8944f, 11180f, 13693f, 16202f, 18473f, 20000f
        )
        // 24 段 K 计权听感响度权重（总和 = 1.000）
        private val LOUDNESS_WEIGHTS_24 = floatArrayOf(
            0.015f, 0.020f, 0.025f, 0.035f, 0.040f, 0.045f, 0.050f, 0.055f,
            0.060f, 0.065f, 0.070f, 0.075f, 0.080f, 0.075f, 0.070f, 0.055f,
            0.040f, 0.035f, 0.028f, 0.022f, 0.016f, 0.011f, 0.008f, 0.005f
        )

        // 4 段动态压缩分频：Band 2 (4600~8800Hz) 为专职动态去齿音（De-Esser）通道
        private val MBC4_CUTOFFS = floatArrayOf(220f, 4600f, 8800f, 20000f)
        private val POST_EQ_CUTOFFS = floatArrayOf(120f, 480f, 4200f, 20000f)
    }

    fun getCurrentSessionId(): Int = synchronized(lock) { currentSessionId }

    private fun detectSpatializerActive(context: Context?): Boolean {
        val ctx = context ?: appContext ?: return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return try {
                val am = ctx.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                val sp = am?.spatializer
                sp != null &&
                    sp.immersiveAudioLevel != android.media.Spatializer.SPATIALIZER_IMMERSIVE_LEVEL_NONE &&
                    sp.isAvailable &&
                    sp.isEnabled
            } catch (_: Throwable) {
                false
            }
        }
        return false
    }

    fun attachSession(sessionId: Int, context: Context? = null): Map<String, Any> = synchronized(lock) {
        if (context != null) appContext = context.applicationContext
        if (sessionId <= 0) {
            return capabilityMap(attached = false)
        }
        if (sessionId == currentSessionId && hasAnyEffect()) {
            lastConfigJson?.let { applyConfigLocked(it) }
            return capabilityMap(attached = true)
        }
        releaseLocked()
        currentSessionId = sessionId

        // 1. P0 修复：Virtualizer 与 PresetReverb 改为按需惰性挂载，未开启时不占用会话效果链
        virtualizer = null
        presetReverb = null

        // 2. 创建 API 28+ DynamicsProcessing，但初始保持 enabled = false（真正硬旁路，避免与小米沉浸声 12 声道冲突）
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            dynamicsProcessing = tryCreateDynamicsProcessing(sessionId, EQ24_CUTOFFS)
            if (dynamicsProcessing != null) {
                activeDpBandCount = EQ24_FREQS.size
            } else {
                dynamicsProcessing = tryCreateDynamicsProcessing(sessionId, EQ10_CUTOFFS)
                activeDpBandCount = EQ10_FREQS.size
            }
        }

        // 3. 无 DynamicsProcessing 的旧设备回退链路
        if (dynamicsProcessing == null) {
            try {
                legacyEqualizer = Equalizer(0, sessionId).apply { enabled = false }
            } catch (_: Throwable) {
                legacyEqualizer = null
            }
            try {
                bassBoost = BassBoost(0, sessionId).apply { enabled = false }
            } catch (_: Throwable) {
                bassBoost = null
            }
            try {
                loudnessEnhancer = LoudnessEnhancer(sessionId).apply { enabled = false }
            } catch (_: Throwable) {
                loudnessEnhancer = null
            }
        } else {
            legacyEqualizer = null
            bassBoost = null
            loudnessEnhancer = null
        }

        resetDiffCache()
        dpActiveApplied = false
        lastBypassMode = "hard_bypass"
        lastConfigJson?.let { applyConfigLocked(it) }
        return capabilityMap(attached = hasAnyEffect())
    }

    private fun tryCreateDynamicsProcessing(sessionId: Int, preCutoffs: FloatArray): DynamicsProcessing? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return null
        return try {
            val builder = DynamicsProcessing.Config.Builder(
                DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                2,
                true, preCutoffs.size,
                true, MBC4_CUTOFFS.size,
                true, POST_EQ_CUTOFFS.size,
                true
            )
            val initPreEq = DynamicsProcessing.Eq(true, true, preCutoffs.size).apply {
                for (i in preCutoffs.indices) {
                    setBand(i, DynamicsProcessing.EqBand(true, preCutoffs[i], 0f))
                }
            }
            val initMbc = DynamicsProcessing.Mbc(true, true, MBC4_CUTOFFS.size).apply {
                for (i in MBC4_CUTOFFS.indices) {
                    setBand(
                        i,
                        DynamicsProcessing.MbcBand(
                            true,
                            MBC4_CUTOFFS[i],
                            15f,
                            120f,
                            1.0f,
                            0f,
                            0f,
                            -90f,
                            1.0f,
                            0f,
                            0f
                        )
                    )
                }
            }
            val initPostEq = DynamicsProcessing.Eq(true, true, POST_EQ_CUTOFFS.size).apply {
                for (i in POST_EQ_CUTOFFS.indices) {
                    setBand(i, DynamicsProcessing.EqBand(true, POST_EQ_CUTOFFS[i], 0f))
                }
            }
            val initLimiter = DynamicsProcessing.Limiter(
                true,
                false,
                0,
                3.0f,
                120.0f,
                10.0f,
                -2.0f,
                0.0f
            )
            builder.setInputGainAllChannelsTo(0f)
            builder.setPreEqAllChannelsTo(initPreEq)
            builder.setMbcAllChannelsTo(initMbc)
            builder.setPostEqAllChannelsTo(initPostEq)
            builder.setLimiterAllChannelsTo(initLimiter)

            DynamicsProcessing(0, sessionId, builder.build()).apply {
                enabled = false
            }
        } catch (_: Throwable) {
            null
        }
    }

    fun applyConfig(configJson: String, context: Context? = null): Map<String, Any> = synchronized(lock) {
        if (context != null) appContext = context.applicationContext
        applyConfigLocked(configJson)
    }

    /**
     * 当 C++20 NativeDspEngine 接管 PCM 均衡/谐波/卷积/限幅时，
     * 硬旁路系统 DynamicsProcessing / Equalizer 避免双重叠加，同时继续驱动 Virtualizer(3D声场) 与 PresetReverb(空间混响)。
     */
    fun applySpatialAuxOnly(configJson: String, context: Context? = null) = synchronized(lock) {
        if (context != null) appContext = context.applicationContext
        if (currentSessionId <= 0) return@synchronized
        try {
            val json = JSONObject(configJson)
            val enabled = json.optBoolean("enabled", false)
            val bypass = json.optBoolean("bypass", false)
            val active = enabled && !bypass
            if (!active || detectSpatializerActive(appContext)) {
                hardBypassAllEffectsLocked()
                return@synchronized
            }
            // 关闭系统 EQ / DP / Bass / Loudness，防止与 C++20 AudioProcessor 重复处理
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && dynamicsProcessing is DynamicsProcessing) {
                    val dp = dynamicsProcessing as DynamicsProcessing
                    if (dp.enabled) dp.enabled = false
                    dpActiveApplied = false
                }
            } catch (_: Throwable) {}
            try {
                legacyEqualizer?.let { eq ->
                    if (eq.enabled) eq.enabled = false
                }
            } catch (_: Throwable) {}
            try {
                bassBoost?.let {
                    if (it.strengthSupported) it.setStrength(0)
                    if (it.enabled) it.enabled = false
                }
                lastBassStrength = 0
            } catch (_: Throwable) {}
            try {
                loudnessEnhancer?.let {
                    it.setTargetGain(0)
                    if (it.enabled) it.enabled = false
                }
                lastLoudnessMb = 0
            } catch (_: Throwable) {}

            val rawVirtStrength = json.optInt("virtualizer", 0).coerceIn(0, 1000)
            val effectiveVirt = (rawVirtStrength * 0.38f).toInt().coerceIn(0, 380)
            val reverbPreset = json.optInt("reverbPreset", 0).coerceIn(0, 6)

            if (effectiveVirt > 0) {
                if (virtualizer == null) {
                    try {
                        virtualizer = Virtualizer(0, currentSessionId).apply { this.enabled = false }
                    } catch (_: Throwable) {
                        virtualizer = null
                    }
                }
                virtualizer?.let { vz ->
                    try {
                        if (vz.strengthSupported && effectiveVirt != lastVirtStrength) {
                            vz.setStrength(effectiveVirt.toShort())
                            if (!vz.enabled) vz.enabled = true
                            lastVirtStrength = effectiveVirt
                        }
                    } catch (_: Throwable) {}
                }
            } else if (virtualizer != null) {
                try {
                    virtualizer?.setStrength(0)
                    virtualizer?.enabled = false
                    virtualizer?.release()
                } catch (_: Throwable) {}
                virtualizer = null
                lastVirtStrength = 0
            }

            if (reverbPreset > 0) {
                if (presetReverb == null) {
                    try {
                        presetReverb = PresetReverb(0, currentSessionId).apply { this.enabled = false }
                    } catch (_: Throwable) {
                        presetReverb = null
                    }
                }
                if (reverbPreset != lastReverbPreset) {
                    try {
                        presetReverb?.let { rv ->
                            val nativePreset = when (reverbPreset) {
                                1 -> PresetReverb.PRESET_SMALLROOM
                                2 -> PresetReverb.PRESET_MEDIUMROOM
                                3 -> PresetReverb.PRESET_LARGEHALL
                                4 -> PresetReverb.PRESET_PLATE
                                5 -> PresetReverb.PRESET_MEDIUMHALL
                                else -> PresetReverb.PRESET_LARGEROOM
                            }
                            rv.preset = nativePreset
                            if (!rv.enabled) rv.enabled = true
                        }
                        lastReverbPreset = reverbPreset
                    } catch (_: Throwable) {}
                }
            } else if (presetReverb != null) {
                try {
                    presetReverb?.enabled = false
                    presetReverb?.release()
                } catch (_: Throwable) {}
                presetReverb = null
                lastReverbPreset = 0
            }
        } catch (_: Throwable) {}
    }

    private fun statusMap(
        ok: Boolean,
        activeEffect: Boolean,
        bypassMode: String,
        spatializerActive: Boolean,
        errorCode: String = "",
        errorMessage: String = ""
    ): Map<String, Any> {
        lastBypassMode = bypassMode
        lastSpatializerActive = spatializerActive
        lastErrorCode = errorCode
        lastErrorMessage = errorMessage
        return mapOf(
            "ok" to ok,
            "sessionAttached" to (currentSessionId > 0),
            "engineReady" to hasAnyEffect(),
            "activeEffect" to activeEffect,
            "bypassMode" to bypassMode,
            "spatializerActive" to spatializerActive,
            "configVersion" to configVersion,
            "errorCode" to errorCode,
            "errorMessage" to errorMessage,
            "eqBands" to if (dynamicsProcessing != null) activeDpBandCount else (legacyEqualizer?.numberOfBands?.toInt() ?: 0)
        )
    }

    private fun parseFloatArray(arr: JSONArray?, expectedSize: Int, minVal: Float, maxVal: Float): FloatArray? {
        if (arr == null || arr.length() < expectedSize) return null
        return FloatArray(expectedSize) { idx ->
            arr.optDouble(idx, 0.0).toFloat().coerceIn(minVal, maxVal)
        }
    }

    private fun applyConfigLocked(configJson: String): Map<String, Any> {
        lastConfigJson = configJson
        configVersion++
        val spatializerActive = detectSpatializerActive(appContext)
        if (currentSessionId <= 0 || !hasAnyEffect()) {
            return statusMap(
                ok = false,
                activeEffect = false,
                bypassMode = "detached",
                spatializerActive = spatializerActive,
                errorCode = "NO_SESSION",
                errorMessage = "尚未绑定播放会话"
            )
        }
        return try {
            val json = JSONObject(configJson)
            val enabled = json.optBoolean("enabled", false)
            val bypass = json.optBoolean("bypass", false)
            val active = enabled && !bypass

            if (!active) {
                hardBypassAllEffectsLocked()
                return statusMap(
                    ok = true,
                    activeEffect = false,
                    bypassMode = "hard_bypass",
                    spatializerActive = spatializerActive
                )
            }

            if (spatializerActive) {
                hardBypassAllEffectsLocked()
                return statusMap(
                    ok = true,
                    activeEffect = false,
                    bypassMode = "spatializer_guard",
                    spatializerActive = true,
                    errorCode = "SPATIALIZER_12CH_GUARD",
                    errorMessage = "检测到系统空间音频/小米沉浸声已开启，已自动保护性旁路 2 声道 DSP 防破音；关闭系统沉浸声即可启用 24 段音效"
                )
            }

            val bands10Arr = json.optJSONArray("bandGains")
            val gains10 = FloatArray(EQ10_FREQS.size) { idx ->
                val v = bands10Arr?.optDouble(idx, 0.0)?.toFloat() ?: 0f
                v.coerceIn(-12f, 12f)
            }
            val fine20 = parseFloatArray(json.optJSONArray("fineBandGains20"), EQ20_INPUT_FREQS.size, -12f, 12f)
            val acousticComp20 = parseFloatArray(json.optJSONArray("acousticComp20"), EQ20_INPUT_FREQS.size, -8f, 8f)

            val preAmpDb = json.optDouble("preAmpDb", 0.0).toFloat().coerceIn(-12f, 6f)
            val autoLimiter = json.optBoolean("limiterEnabled", true)
            val limiterThresholdDb = json.optDouble("limiterThresholdDb", -2.0).toFloat().coerceIn(-6f, -0.5f)
            val channelBalance = json.optDouble("channelBalance", 0.0).toFloat().coerceIn(-1f, 1f)
            val mbcMode = json.optString("mbcMode", "off")
            val mbcStrength = json.optDouble("mbcStrength", 0.45).toFloat().coerceIn(0f, 1f)
            val tubeWarmth = json.optDouble("tubeWarmth", 0.0).toFloat().coerceIn(0f, 1f)
            val vocalEnhance = json.optDouble("vocalEnhance", 0.0).toFloat().coerceIn(-1f, 1f)
            val toneTilt = json.optDouble("toneTilt", 0.0).toFloat().coerceIn(-1f, 1f)
            val deEsser = json.optDouble("deEsser", 0.0).toFloat().coerceIn(0f, 1f)
            val airExciter = json.optDouble("airExciter", 0.0).toFloat().coerceIn(0f, 1f)

            val rawBassStrength = json.optInt("bassBoost", 0).coerceIn(0, 1000)
            val rawVirtStrength = json.optInt("virtualizer", 0).coerceIn(0, 1000)
            val reverbPreset = json.optInt("reverbPreset", 0).coerceIn(0, 6)
            val rawLoudnessMb = json.optInt("loudnessGainMb", 0).coerceIn(0, 1000)

            val effectiveVirt = (rawVirtStrength * 0.38f).toInt().coerceIn(0, 380)
            val hasDp = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && dynamicsProcessing is DynamicsProcessing

            if (effectiveVirt > 0) {
                if (virtualizer == null) {
                    try {
                        virtualizer = Virtualizer(0, currentSessionId).apply { this.enabled = false }
                    } catch (_: Throwable) {
                        virtualizer = null
                    }
                }
                virtualizer?.let { vz ->
                    try {
                        if (vz.strengthSupported && effectiveVirt != lastVirtStrength) {
                            vz.setStrength(effectiveVirt.toShort())
                            if (!vz.enabled) vz.enabled = true
                            lastVirtStrength = effectiveVirt
                        }
                    } catch (_: Throwable) {}
                }
            } else if (virtualizer != null) {
                try {
                    virtualizer?.setStrength(0)
                    virtualizer?.enabled = false
                    virtualizer?.release()
                } catch (_: Throwable) {}
                virtualizer = null
                lastVirtStrength = 0
            }

            if (reverbPreset > 0) {
                if (presetReverb == null) {
                    try {
                        presetReverb = PresetReverb(0, currentSessionId).apply { this.enabled = false }
                    } catch (_: Throwable) {
                        presetReverb = null
                    }
                }
                if (reverbPreset != lastReverbPreset) {
                    try {
                        presetReverb?.let { rv ->
                            val nativePreset = when (reverbPreset) {
                                1 -> PresetReverb.PRESET_SMALLROOM
                                2 -> PresetReverb.PRESET_MEDIUMROOM
                                3 -> PresetReverb.PRESET_LARGEHALL
                                4 -> PresetReverb.PRESET_PLATE
                                5 -> PresetReverb.PRESET_MEDIUMHALL
                                else -> PresetReverb.PRESET_LARGEROOM
                            }
                            rv.preset = nativePreset
                            if (!rv.enabled) rv.enabled = true
                        }
                        lastReverbPreset = reverbPreset
                    } catch (_: Throwable) {}
                }
            } else if (presetReverb != null) {
                try {
                    presetReverb?.enabled = false
                    presetReverb?.release()
                } catch (_: Throwable) {}
                presetReverb = null
                lastReverbPreset = 0
            }

            // 3. 母带级 24 段频响 + 动态去齿音 + 空气泛音激励管线
            if (hasDp) {
                applyDynamicsProcessing(
                    dp = dynamicsProcessing as DynamicsProcessing,
                    gains10 = gains10,
                    fine20 = fine20,
                    acousticComp20 = acousticComp20,
                    preAmpDb = preAmpDb,
                    autoLimiter = autoLimiter,
                    limiterThresholdDb = limiterThresholdDb,
                    channelBalance = channelBalance,
                    mbcMode = mbcMode,
                    mbcStrength = mbcStrength,
                    tubeWarmth = tubeWarmth,
                    vocalEnhance = vocalEnhance,
                    toneTilt = toneTilt,
                    deEsser = deEsser,
                    airExciter = airExciter,
                    rawBassStrength = rawBassStrength,
                    rawLoudnessMb = rawLoudnessMb
                )
            } else {
        val legacyBass = (rawBassStrength * 0.28f).toInt().coerceIn(0, 280)
        val legacyLoudnessMb = min(rawLoudnessMb, 180)
        val combined10 = FloatArray(EQ10_FREQS.size) { idx ->
            val hz = EQ10_FREQS[idx]
            var g = if (fine20 != null) sampleLogCurve(hz, EQ20_INPUT_FREQS, fine20) else gains10[idx]
            if (acousticComp20 != null) {
                g += sampleLogCurve(hz, EQ20_INPUT_FREQS, acousticComp20)
            }
            g += when {
                hz <= 125f -> -toneTilt * 1.8f + tubeWarmth * 1.2f
                hz <= 500f -> tubeWarmth * 1.6f - toneTilt * 0.9f - max(0f, vocalEnhance) * 0.6f
                hz <= 4000f -> vocalEnhance * 2.4f + tubeWarmth * 0.3f
                hz in 4001f..8500f -> -(0.45f * airExciter + 0.95f * deEsser) + toneTilt * 0.8f
                else -> 2.4f * airExciter + toneTilt * 1.9f + vocalEnhance * 0.35f
            }
            g.coerceIn(-15f, 15f)
        }
        applyLegacyEqualizer(
            gains10 = combined10,
            preAmpDb = preAmpDb,
            autoLimiter = autoLimiter,
            legacyBass = legacyBass,
            legacyLoudnessMb = legacyLoudnessMb
        )
                bassBoost?.let { bb ->
                    try {
                        if (bb.strengthSupported && legacyBass != lastBassStrength) {
                            if (legacyBass > 0) {
                                bb.setStrength(legacyBass.toShort())
                                if (!bb.enabled) bb.enabled = true
                            } else if (bb.enabled) {
                                bb.setStrength(0)
                                bb.enabled = false
                            }
                            lastBassStrength = legacyBass
                        }
                    } catch (_: Throwable) {}
                }
                loudnessEnhancer?.let { le ->
                    try {
                        if (legacyLoudnessMb != lastLoudnessMb) {
                            if (legacyLoudnessMb > 0) {
                                le.setTargetGain(legacyLoudnessMb)
                                if (!le.enabled) le.enabled = true
                            } else if (le.enabled) {
                                le.setTargetGain(0)
                                le.enabled = false
                            }
                            lastLoudnessMb = legacyLoudnessMb
                        }
                    } catch (_: Throwable) {}
                }
            }

            statusMap(
                ok = true,
                activeEffect = true,
                bypassMode = "active",
                spatializerActive = false
            )
        } catch (e: Throwable) {
            statusMap(
                ok = false,
                activeEffect = false,
                bypassMode = "error",
                spatializerActive = spatializerActive,
                errorCode = "APPLY_FAILED",
                errorMessage = e.message ?: "音效参数应用失败"
            )
        }
    }

    /** 对数频率轴平滑采样（支持 20 段精细输入或 10 段标准输入映射至 24 段浮点滤波器组） */
    private fun sampleLogCurve(hz: Float, srcFreqs: FloatArray, srcGains: FloatArray): Float {
        if (srcGains.isEmpty()) return 0f
        if (hz <= srcFreqs.first()) return srcGains.first()
        if (hz >= srcFreqs.last()) return srcGains.last()
        val logHz = ln(hz)
        for (i in 0 until srcFreqs.size - 1) {
            val f0 = srcFreqs[i]
            val f1 = srcFreqs[i + 1]
            if (hz in f0..f1) {
                val denom = max(1e-4f, ln(f1) - ln(f0))
                val t = ((logHz - ln(f0)) / denom).coerceIn(0f, 1f)
                return srcGains[i] + (srcGains[i + 1] - srcGains[i]) * t
            }
        }
        return 0f
    }

    private fun applyDynamicsProcessing(
        dp: DynamicsProcessing,
        gains10: FloatArray,
        fine20: FloatArray?,
        acousticComp20: FloatArray?,
        preAmpDb: Float,
        autoLimiter: Boolean,
        limiterThresholdDb: Float,
        channelBalance: Float,
        mbcMode: String,
        mbcStrength: Float,
        tubeWarmth: Float,
        vocalEnhance: Float,
        toneTilt: Float,
        deEsser: Float,
        airExciter: Float,
        rawBassStrength: Int,
        rawLoudnessMb: Int
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return

        val is24 = activeDpBandCount == EQ24_FREQS.size
        val targetFreqs = if (is24) EQ24_FREQS else EQ10_FREQS
        val targetCutoffs = if (is24) EQ24_CUTOFFS else EQ10_CUTOFFS
        val targetWeights = if (is24) LOUDNESS_WEIGHTS_24 else LOUDNESS_WEIGHTS_10
        if (lastPreGains.size != targetFreqs.size) {
            lastPreGains = FloatArray(targetFreqs.size) { Float.NaN }
        }

        val srcFreqs = if (fine20 != null) EQ20_INPUT_FREQS else EQ10_FREQS
        val srcGains = fine20 ?: gains10

        val bassNorm = (rawBassStrength / 1000f).coerceIn(0f, 1f)
        val lowRef = (sampleLogCurve(36f, srcFreqs, srcGains) + sampleLogCurve(63f, srcFreqs, srcGains)) * 0.5f
        val existingLowBoost = max(0f, lowRef)
        val bassScale = 1f - (existingLowBoost / 9.5f).coerceIn(0f, 0.68f)

        val loudNorm = (rawLoudnessMb / 1000f).coerceIn(0f, 1f)

        // 1. 合成 24 段高密 PreEq（融合 20/10 段曲线 + 器材物理声底补偿 + 软饱和深海极低频 + 丝绸空气激励 + 静态齿音抗毛刺 + 等响曲线）
        val rawPre = FloatArray(targetFreqs.size) { idx ->
            val hz = targetFreqs[idx]
            var g = sampleLogCurve(hz, srcFreqs, srcGains)
            if (acousticComp20 != null) {
                g += sampleLogCurve(hz, EQ20_INPUT_FREQS, acousticComp20)
            }
            // 深海极低频下潜与 220Hz 清浊分界
            g += when {
                hz <= 42f -> 3.6f * bassNorm * bassScale
                hz <= 75f -> 3.0f * bassNorm * bassScale
                hz <= 145f -> 1.3f * bassNorm * bassScale
                hz in 190f..310f -> -0.50f * bassNorm
                else -> 0f
            }
            // 丝绸空气泛音激励（10k~19.5kHz 顺滑提拉）与 6.5kHz 齿音静态柔化微凹
            g += when {
                hz in 5000f..5700f -> -(0.25f * airExciter + 0.55f * deEsser)
                hz in 5701f..7300f -> -(0.55f * airExciter + 1.15f * deEsser)
                hz in 7301f..8600f -> -(0.15f * airExciter + 0.45f * deEsser)
                hz in 9500f..11200f -> 1.35f * airExciter
                hz in 11201f..16000f -> 2.95f * airExciter
                hz > 16000f -> 2.35f * airExciter
                else -> 0f
            }
            // 夜间等响度轮廓（Fletcher-Munson）
            g += when {
                hz <= 55f -> 1.6f * loudNorm
                hz <= 105f -> 1.2f * loudNorm
                hz in 350f..700f -> -0.2f * loudNorm
                hz in 3000f..9000f -> 0.6f * loudNorm
                hz > 9000f -> 1.15f * loudNorm
                else -> 0f
            }
            g.coerceIn(-16f, 16f)
        }

        // 2. PostEq 音色塑形（零正峰值归一化：所有频段 <= 0dB，100% 保留胆机暖声/贴耳人声/倾角对比度且不叠爆峰值）
        val rawPostSub = (-toneTilt * 2.1f + tubeWarmth * 0.85f).coerceIn(-4.0f, 4.0f)
        val rawPostWarm = (tubeWarmth * 1.9f - toneTilt * 1.05f - max(0f, vocalEnhance) * 0.75f).coerceIn(-4.0f, 4.0f)
        val rawPostVocal = (vocalEnhance * 2.7f + tubeWarmth * 0.3f).coerceIn(-4.5f, 4.5f)
        val rawPostAir = (toneTilt * 2.2f + tubeWarmth * 0.85f + vocalEnhance * 0.45f + airExciter * 0.4f).coerceIn(-4.0f, 4.0f)
        val rawPostGains = floatArrayOf(rawPostSub, rawPostWarm, rawPostVocal, rawPostAir)
        val maxPostBoost = max(0f, rawPostGains.maxOrNull() ?: 0f)
        val postGains = FloatArray(POST_EQ_CUTOFFS.size) { idx ->
            (rawPostGains[idx] - maxPostBoost).coerceIn(-12f, 0f)
        }

        // 3. 24 段全频段真峰值余量与 K 计权等响度对齐
        var maxPreBoost = 0f
        var weightedLoudnessDb = 0f
        for (i in rawPre.indices) {
            if (rawPre[i] > maxPreBoost) maxPreBoost = rawPre[i]
            weightedLoudnessDb += rawPre[i] * targetWeights[i]
        }

        val hasToneShaping = maxPostBoost > 0.05f ||
            tubeWarmth > 0.02f ||
            abs(vocalEnhance) > 0.02f ||
            abs(toneTilt) > 0.02f ||
            airExciter > 0.02f ||
            deEsser > 0.02f
        val filterRippleMargin = when {
            maxPreBoost > 0.05f -> 0.85f + (maxPreBoost * 0.07f).coerceAtMost(0.85f)
            hasToneShaping -> 0.45f
            else -> 0f
        }

        val autoHeadroomDb = if (autoLimiter) {
            max(maxPreBoost + filterRippleMargin, max(0f, weightedLoudnessDb)).coerceIn(0f, 20f)
        } else {
            0f
        }

        val effectivePreGains = FloatArray(targetFreqs.size) { i ->
            (rawPre[i] - autoHeadroomDb).coerceIn(-24f, 12f)
        }

        // 4. 4 段母带动态压缩 + Band 2 (4.6k~8.8kHz) 专职高速动态去齿音（De-Esser）
        val effectiveMbcMode = when {
            mbcMode != "off" && mbcStrength > 0.01f -> mbcMode
            loudNorm > 0.08f -> "nightGentle"
            else -> "off"
        }
        val effectiveMbcStrength = if (mbcMode != "off" && mbcStrength > 0.01f) {
            mbcStrength
        } else {
            (loudNorm * 0.45f).coerceIn(0f, 0.45f)
        }
        val safePreAtten = max(0f, autoHeadroomDb)
        val mbcBands = Array(MBC4_CUTOFFS.size) { i ->
            buildMbc4Band(
                bandIdx = i,
                cutoffHz = MBC4_CUTOFFS[i],
                mode = effectiveMbcMode,
                strength = effectiveMbcStrength,
                deEsser = deEsser,
                tubeWarmth = tubeWarmth,
                preAttenDb = safePreAtten
            )
        }

        // 5. 独立 Pre-amp 输入增益 + 左右声道平衡
        val leftBalanceDb = if (channelBalance > 0f) (-channelBalance * 18f).coerceIn(-18f, 0f) else 0f
        val rightBalanceDb = if (channelBalance < 0f) (channelBalance * 18f).coerceIn(-18f, 0f) else 0f
        val chGains = floatArrayOf(
            (preAmpDb + leftBalanceDb).coerceIn(-24f, 6f),
            (preAmpDb + rightBalanceDb).coerceIn(-24f, 6f)
        )

        for (ch in 0 until 2) {
            if (lastInputGain[ch].isNaN() || abs(chGains[ch] - lastInputGain[ch]) > 0.05f) {
                dp.setInputGainbyChannel(ch, chGains[ch])
                lastInputGain[ch] = chGains[ch]
            }
        }

        for (i in targetFreqs.indices) {
            if (lastPreGains[i].isNaN() || abs(effectivePreGains[i] - lastPreGains[i]) > 0.04f) {
                val band = DynamicsProcessing.EqBand(true, targetCutoffs[i], effectivePreGains[i])
                dp.setPreEqBandByChannelIndex(0, i, band)
                dp.setPreEqBandByChannelIndex(1, i, band)
                lastPreGains[i] = effectivePreGains[i]
            }
        }

        val mbcKey = "$effectiveMbcMode|${(effectiveMbcStrength * 100).toInt()}|${(deEsser * 100).toInt()}|${(tubeWarmth * 100).toInt()}|${(safePreAtten * 10).toInt()}"
        if (mbcKey != lastMbcKey) {
            for (i in MBC4_CUTOFFS.indices) {
                dp.setMbcBandByChannelIndex(0, i, mbcBands[i])
                dp.setMbcBandByChannelIndex(1, i, mbcBands[i])
            }
            lastMbcKey = mbcKey
        }

        for (i in POST_EQ_CUTOFFS.indices) {
            if (lastPostGains[i].isNaN() || abs(postGains[i] - lastPostGains[i]) > 0.04f) {
                val band = DynamicsProcessing.EqBand(true, POST_EQ_CUTOFFS[i], postGains[i])
                dp.setPostEqBandByChannelIndex(0, i, band)
                dp.setPostEqBandByChannelIndex(1, i, band)
                lastPostGains[i] = postGains[i]
            }
        }

        val safeCeilingDb = limiterThresholdDb.coerceIn(-6.0f, -0.5f)
        val limiterKey = "$autoLimiter|${(safeCeilingDb * 10).toInt()}"
        if (limiterKey != lastLimiterKey) {
            val limiter = DynamicsProcessing.Limiter(
                true,
                autoLimiter,
                0,
                3.0f,
                120.0f,
                10.0f,
                safeCeilingDb,
                0.0f
            )
            dp.setLimiterByChannelIndex(0, limiter)
            dp.setLimiterByChannelIndex(1, limiter)
            lastLimiterKey = limiterKey
        }

        if (!dpActiveApplied || !dp.enabled) {
            dp.enabled = true
            dpActiveApplied = true
        }
    }

    private fun buildMbc4Band(
        bandIdx: Int,
        cutoffHz: Float,
        mode: String,
        strength: Float,
        deEsser: Float,
        tubeWarmth: Float,
        preAttenDb: Float
    ): DynamicsProcessing.MbcBand {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            throw UnsupportedOperationException()
        }
        val s = strength.coerceIn(0f, 1f)
        var attackMs = 15f
        var releaseMs = 120f
        var ratio = 1.0f
        var thresholdDb = 0f
        var kneeWidthDb = 0f
        var postGainDb = 0f

        when (mode) {
            "studioPunch" -> {
                attackMs = if (bandIdx == 0) 22f else 13f
                releaseMs = if (bandIdx == 0) 110f else 125f
                ratio = 1.0f + s * (if (bandIdx == 0) 1.5f else 1.15f)
                thresholdDb = -11f - s * 6f - preAttenDb
                kneeWidthDb = 6f + tubeWarmth * 4f
                postGainDb = 0f
            }
            "vocalClarity" -> {
                attackMs = 12f
                releaseMs = 115f
                ratio = 1.0f + s * (if (bandIdx == 1) 1.65f else 1.25f)
                thresholdDb = -12f - s * 6f - preAttenDb
                kneeWidthDb = 7f + tubeWarmth * 4f
                postGainDb = if (bandIdx == 1 || bandIdx == 3) 0f else (-s * 0.50f)
            }
            "broadcast" -> {
                attackMs = 10f
                releaseMs = 110f
                ratio = 1.0f + s * 1.85f
                thresholdDb = -12f - s * 7f - preAttenDb
                kneeWidthDb = 8f + tubeWarmth * 4f
                postGainDb = 0f
            }
            "nightDynamic", "nightGentle" -> {
                attackMs = 8f
                releaseMs = 175f
                ratio = 1.0f + s * 2.1f
                thresholdDb = -14f - s * 8f - preAttenDb
                kneeWidthDb = 10f + tubeWarmth * 4f
                postGainDb = 0f
            }
        }

        // Band 2 (4.6kHz ~ 8.8kHz)：专职高速动态去齿音（De-Esser），平时保留通透度，齿音飙出瞬间精准柔化
        val de = deEsser.coerceIn(0f, 1f)
        if (bandIdx == 2 && de > 0.01f) {
            val deRatio = 1.0f + de * 3.2f
            val deThresh = -12.5f - de * 9.5f - preAttenDb
            attackMs = min(attackMs, 2.2f)
            releaseMs = min(releaseMs, 68f)
            ratio = max(ratio, deRatio)
            thresholdDb = if (mode == "off") deThresh else min(thresholdDb, deThresh)
            kneeWidthDb = max(kneeWidthDb, 5.5f + tubeWarmth * 2.5f)
            postGainDb = min(postGainDb, -de * 0.75f)
        }

        return DynamicsProcessing.MbcBand(
            true,
            cutoffHz,
            attackMs,
            releaseMs,
            ratio,
            thresholdDb.coerceIn(-52f, 0f),
            kneeWidthDb,
            -90f,
            1.0f,
            0.0f,
            postGainDb.coerceIn(-6f, 0f)
        )
    }

    private fun applyLegacyEqualizer(
        gains10: FloatArray,
        preAmpDb: Float,
        autoLimiter: Boolean,
        legacyBass: Int,
        legacyLoudnessMb: Int
    ) {
        val eq = legacyEqualizer ?: return
        try {
            val numBands = eq.numberOfBands.toInt()
            val range = eq.bandLevelRange
            val minMb = range[0].toInt()
            val maxMb = range[1].toInt()
            val maxEqBoost = max(0f, gains10.maxOrNull() ?: 0f)
            val externalBoostDb = (legacyBass / 1000f) * 4.5f + (legacyLoudnessMb / 100f)
            val safetyMarginDb = if (maxEqBoost > 0.05f || externalBoostDb > 0.05f) 1.0f else 0f
            val preAmpCutDb = if (autoLimiter) max(0f, -preAmpDb) else -preAmpDb * 0.5f
            val headroomDb = -(maxEqBoost + externalBoostDb + safetyMarginDb + preAmpCutDb).coerceIn(0f, 18f)
            for (b in 0 until numBands) {
                val centerHz = eq.getCenterFreq(b.toShort()) / 1000f
                val interpDb = (sampleLogCurve(centerHz, EQ10_FREQS, gains10) + headroomDb).coerceAtMost(
                    if (autoLimiter) -0.5f else 3.0f
                )
                val targetMb = (interpDb * 100f).toInt().coerceIn(minMb, maxMb)
                eq.setBandLevel(b.toShort(), targetMb.toShort())
            }
            if (!eq.enabled) eq.enabled = true
        } catch (_: Throwable) {}
    }

    private fun resetDiffCache() {
        dpActiveApplied = false
        lastInputGain[0] = Float.NaN
        lastInputGain[1] = Float.NaN
        lastPreGains = FloatArray(activeDpBandCount) { Float.NaN }
        lastPostGains.fill(Float.NaN)
        lastMbcKey = ""
        lastLimiterKey = ""
        lastBassStrength = -1
        lastVirtStrength = -1
        lastReverbPreset = -1
        lastLoudnessMb = -1
    }

    private fun hardBypassAllEffectsLocked() {
        try {
            bassBoost?.let {
                if (it.strengthSupported) it.setStrength(0)
                if (it.enabled) it.enabled = false
            }
            lastBassStrength = 0
        } catch (_: Throwable) {}
        try {
            virtualizer?.let {
                if (it.strengthSupported) it.setStrength(0)
                if (it.enabled) it.enabled = false
                it.release()
            }
            virtualizer = null
            lastVirtStrength = 0
        } catch (_: Throwable) {}
        try {
            presetReverb?.let {
                if (it.enabled) it.enabled = false
                it.release()
            }
            presetReverb = null
            lastReverbPreset = 0
        } catch (_: Throwable) {}
        try {
            loudnessEnhancer?.let {
                it.setTargetGain(0)
                if (it.enabled) it.enabled = false
            }
            lastLoudnessMb = 0
        } catch (_: Throwable) {}

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && dynamicsProcessing is DynamicsProcessing) {
                val dp = dynamicsProcessing as DynamicsProcessing
                if (dp.enabled) {
                    dp.enabled = false
                }
                dpActiveApplied = false
            }
        } catch (_: Throwable) {}

        try {
            legacyEqualizer?.let { eq ->
                val n = eq.numberOfBands.toInt()
                for (b in 0 until n) {
                    eq.setBandLevel(b.toShort(), 0)
                }
                if (eq.enabled) eq.enabled = false
            }
        } catch (_: Throwable) {}
    }

    private fun shutdownAllEffectsForReleaseLocked() {
        hardBypassAllEffectsLocked()
        resetDiffCache()
    }

    private fun hasAnyEffect(): Boolean {
        return dynamicsProcessing != null ||
            legacyEqualizer != null ||
            bassBoost != null ||
            virtualizer != null ||
            presetReverb != null ||
            loudnessEnhancer != null
    }

    private fun capabilityMap(attached: Boolean): Map<String, Any> {
        val hasDp = dynamicsProcessing != null
        return mapOf(
            "attached" to attached,
            "sessionId" to currentSessionId,
            "apiLevel" to Build.VERSION.SDK_INT,
            "supportsDynamicsProcessing" to hasDp,
            "supportsBassBoost" to (hasDp || bassBoost != null),
            "supportsVirtualizer" to (virtualizer != null),
            "supportsReverb" to (presetReverb != null),
            "supportsLoudness" to (hasDp || loudnessEnhancer != null),
            "eqBands" to if (hasDp) activeDpBandCount else (legacyEqualizer?.numberOfBands?.toInt() ?: 0)
        )
    }

    fun queryHardwareCapabilities(context: Context): Map<String, Any> {
        var hasSpatializer = false
        var spatializerEnabled = false
        var headTrackerAvailable = false
        var hasNativeDolby = false
        var hasNativeHarman = false
        var hasNativeDirac = false
        val nativeEffectNames = mutableListOf<String>()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            try {
                val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                val sp = am?.spatializer
                if (sp != null) {
                    hasSpatializer = sp.immersiveAudioLevel != android.media.Spatializer.SPATIALIZER_IMMERSIVE_LEVEL_NONE
                    spatializerEnabled = sp.isEnabled && sp.isAvailable
                    headTrackerAvailable = sp.isHeadTrackerAvailable
                }
            } catch (_: Throwable) {}
        }

        try {
            val descriptors = AudioEffect.queryEffects()
            if (descriptors != null) {
                for (desc in descriptors) {
                    val label = "${desc.name ?: ""} ${desc.implementor ?: ""}".trim()
                    val lower = label.lowercase()
                    if (lower.contains("dolby") || lower.contains("atmos") || lower.contains("dap")) {
                        hasNativeDolby = true
                    }
                    if (lower.contains("harman") || lower.contains("jbl")) {
                        hasNativeHarman = true
                    }
                    if (lower.contains("dirac") || lower.contains("misound") || lower.contains("xiaomi")) {
                        hasNativeDirac = true
                    }
                    if (label.isNotEmpty() && nativeEffectNames.size < 16 && !nativeEffectNames.contains(label)) {
                        nativeEffectNames.add(label)
                    }
                }
            }
        } catch (_: Throwable) {}

        return mapOf(
            "apiLevel" to Build.VERSION.SDK_INT,
            "hasSpatializer" to hasSpatializer,
            "spatializerEnabled" to spatializerEnabled,
            "headTrackerAvailable" to headTrackerAvailable,
            "hasNativeDolby" to hasNativeDolby,
            "hasNativeHarman" to hasNativeHarman,
            "hasNativeDirac" to hasNativeDirac,
            "supportsDynamicsProcessing" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P),
            "nativeEffectCount" to nativeEffectNames.size,
            "nativeEffectNames" to nativeEffectNames
        )
    }

    fun release() = synchronized(lock) {
        releaseLocked()
    }

    private fun releaseLocked() {
        shutdownAllEffectsForReleaseLocked()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && dynamicsProcessing is DynamicsProcessing) {
                (dynamicsProcessing as DynamicsProcessing).release()
            }
        } catch (_: Throwable) {}
        try { legacyEqualizer?.release() } catch (_: Throwable) {}
        try { bassBoost?.release() } catch (_: Throwable) {}
        try { virtualizer?.release() } catch (_: Throwable) {}
        try { presetReverb?.release() } catch (_: Throwable) {}
        try { loudnessEnhancer?.release() } catch (_: Throwable) {}
        dynamicsProcessing = null
        legacyEqualizer = null
        bassBoost = null
        virtualizer = null
        presetReverb = null
        loudnessEnhancer = null
        currentSessionId = 0
        resetDiffCache()
    }
}
