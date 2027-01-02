package com.xiangyue.daoyan.music

import android.util.Base64
import android.util.Log
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger
import java.util.zip.CRC32
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * 《享乐》纯原生音频指纹生成与听歌识曲核心（字节级严格对齐 Shazam Discovery v5 / SongRec 协议）：
 * - 零外部依赖，接收 16kHz 单声道 16-bit PCM 样本（麦克风或本机 AudioPlaybackCapture 内录）
 * - 内置去直流偏置（DC Offset Removal）+ 静音门限自适应线性峰值归一化（Smart AGC），极低音量/远距拾音亦可精准提取特征
 * - 2048 零初值环形窗每 128 样本步进 + Hann(2049) 窗 + 2048 点 Radix-2 FFT + 频域前向 3 格扩散 + (-1,-3,-6) 独立时域向后扩散
 * - 完整包含 sp49[bin-1] 局部极值门限、max(1/64, ln(mag)) 对数幅度映射及 TLV 首块 (contents.size + 8) 标准封装与 CRC32 自检
 */
object ShazamSignatureGenerator {

    private const val TAG = "XiangYueSongRec"
    const val SAMPLE_RATE = 16000
    private const val FFT_SIZE = 2048
    private const val HALF_FFT = 1025
    private const val HOP_SIZE = 128
    private const val RING_SIZE = 256

    private const val BAND_250_520 = 0x60030040
    private const val BAND_520_1450 = 0x60030041
    private const val BAND_1450_3500 = 0x60030042
    private const val BAND_3500_5500 = 0x60030043

    private val FREQ_NEIGHBOR_OFFSETS = intArrayOf(-10, -7, -4, -3, 1, 2, 5, 8)
    private val TIME_NEIGHBOR_OFFSETS = intArrayOf(
        -53, -45, 165, 172, 179, 186, 193, 200, 214, 221, 228, 235, 242, 249
    )

    private val DALVIK_USER_AGENTS = arrayOf(
        "Dalvik/2.1.0 (Linux; U; Android 5.0.2; VS980 4G Build/LRX22G)",
        "Dalvik/2.1.0 (Linux; U; Android 6.0.1; SM-G920F Build/MMB29K)",
        "Dalvik/2.1.0 (Linux; U; Android 5.1.1; SM-N910G Build/LMY47X)",
        "Dalvik/2.1.0 (Linux; U; Android 6.0.1; D6603 Build/23.5.A.0.570)",
        "Dalvik/2.1.0 (Linux; U; Android 5.0; SM-N9005 Build/LRX21V)"
    )
    private val uaCounter = AtomicInteger(0)

    private val hannWindow: FloatArray by lazy {
        FloatArray(FFT_SIZE) { i ->
            (0.5 * (1.0 - cos(2.0 * PI * (i + 1) / (FFT_SIZE + 1)))).toFloat()
        }
    }

    private data class FrequencyPeak(
        val fftPassNumber: Int,
        val peakMagnitude: Int,
        val correctedPeakFrequencyBin: Int
    )

    data class SignaturePayload(
        val uri: String,
        val sampleMs: Int,
        val trimmedStartSamples: Int,
        val peakCount: Int
    )

    data class RecognitionMatch(
        val matched: Boolean,
        val title: String = "",
        val artist: String = "",
        val album: String = "",
        val coverUrl: String = "",
        val shazamKey: String = "",
        val offsetSec: Double = -1.0,
        val error: String = ""
    )

    fun computeNormalizedLevel(samples: ShortArray, count: Int): Double {
        if (count <= 0) return 0.0
        var sum = 0.0
        for (i in 0 until count) {
            sum += samples[i].toDouble()
        }
        val mean = sum / count
        var sumSq = 0.0
        for (i in 0 until count) {
            val v = (samples[i] - mean) / 32768.0
            sumSq += v * v
        }
        val rms = sqrt(sumSq / count)
        return (rms * 4.5).coerceIn(0.0, 1.0)
    }

    /**
     * 裁剪录音开头尚未出声的前导静音段，避免前几秒空白稀释有效声纹，同时返回裁剪掉的采样点数以精确补偿同步进度
     */
    fun prepareActiveWindow(
        pcmSamples: ShortArray,
        sampleCount: Int,
        maxWindowSamples: Int = SAMPLE_RATE * 8
    ): Pair<ShortArray, Int> {
        val total = sampleCount.coerceIn(0, pcmSamples.size)
        if (total <= SAMPLE_RATE * 2) {
            return Pair(pcmSamples.copyOf(total), 0)
        }
        val frameWin = 800 // 50ms @ 16kHz
        var firstActive = 0
        var pos = 0
        while (pos + frameWin <= total - SAMPLE_RATE * 2) {
            var peak = 0
            for (i in pos until (pos + frameWin)) {
                val a = abs(pcmSamples[i].toInt())
                if (a > peak) peak = a
            }
            if (peak >= 45) {
                firstActive = max(0, pos - frameWin)
                break
            }
            pos += frameWin
        }
        var startIdx = firstActive
        val remaining = total - startIdx
        if (remaining > maxWindowSamples) {
            startIdx = total - maxWindowSamples
        }
        val sliceLen = total - startIdx
        val out = ShortArray(sliceLen)
        System.arraycopy(pcmSamples, startIdx, out, 0, sliceLen)
        return Pair(out, startIdx)
    }

    /**
     * 去直流偏置 + 低音量自适应线性增益归一化（Smart AGC）：
     * - 消除部分手机麦克风 ADC 直流偏移导致的低频伪峰
     * - 当信号峰值处于 [35, 18000) 时线性放大至目标峰值 20000（最大增益限制 36x，纯底噪不误放大）
     */
    private fun normalizePcmForFingerprinting(raw: ShortArray, length: Int): ShortArray {
        val n = length.coerceIn(0, raw.size)
        if (n == 0) return ShortArray(0)
        var sum = 0L
        for (i in 0 until n) {
            sum += raw[i].toLong()
        }
        val dc = (sum / n).toInt()

        var maxAbs = 0
        for (i in 0 until n) {
            val a = abs(raw[i].toInt() - dc)
            if (a > maxAbs) maxAbs = a
        }

        val gain = if (maxAbs in 35 until 18000) {
            min(36.0, 20000.0 / maxAbs.toDouble())
        } else {
            1.0
        }

        if (dc == 0 && abs(gain - 1.0) < 1e-3) {
            return if (n == raw.size) raw else raw.copyOf(n)
        }

        return ShortArray(n) { i ->
            val centered = (raw[i].toInt() - dc) * gain
            centered.roundToInt().coerceIn(-32768, 32767).toShort()
        }
    }

    fun generateSignaturePayload(
        pcmSamples: ShortArray,
        sampleCount: Int = pcmSamples.size
    ): SignaturePayload? {
        val (windowed, trimmedStart) = prepareActiveWindow(pcmSamples, sampleCount)
        val normalized = normalizePcmForFingerprinting(windowed, windowed.size)
        val totalSamples = (normalized.size / HOP_SIZE) * HOP_SIZE
        if (totalSamples < HOP_SIZE * 52) return null

        val ringSamples = ShortArray(FFT_SIZE)
        var ringSamplesIdx = 0

        val fftOutputs = Array(RING_SIZE) { FloatArray(HALF_FFT) }
        var fftOutputsIdx = 0

        val spreadOutputs = Array(RING_SIZE) { FloatArray(HALF_FFT) }
        var spreadOutputsIdx = 0
        var numSpreadFftsDone = 0

        val bands = arrayOf(
            mutableListOf<FrequencyPeak>(),
            mutableListOf<FrequencyPeak>(),
            mutableListOf<FrequencyPeak>(),
            mutableListOf<FrequencyPeak>()
        )

        val re = FloatArray(FFT_SIZE)
        val im = FloatArray(FFT_SIZE)
        val spreadCopy = FloatArray(HALF_FFT)

        var pos = 0
        while (pos + HOP_SIZE <= totalSamples) {
            // 1. 写入 128 个新样本至 2048 环形样本窗并按最新样本在末尾重排乘 Hann 窗
            System.arraycopy(normalized, pos, ringSamples, ringSamplesIdx, HOP_SIZE)
            ringSamplesIdx = (ringSamplesIdx + HOP_SIZE) and 2047

            for (i in 0 until FFT_SIZE) {
                re[i] = ringSamples[(i + ringSamplesIdx) and 2047].toFloat() * hannWindow[i]
                im[i] = 0f
            }
            fftInPlace(re, im)

            val curFft = fftOutputs[fftOutputsIdx]
            for (k in 0 until HALF_FFT) {
                val power = (re[k] * re[k] + im[k] * im[k]) / 131072.0f
                curFft[k] = if (power < 1e-10f) 1e-10f else power
            }
            fftOutputsIdx = (fftOutputsIdx + 1) and 255

            // 2. 频域前向 3 格扩散 + 独立时域 (-1, -3, -6) 向后扩散（严格对齐 SongRec do_peak_spreading）
            val curSpread = spreadOutputs[spreadOutputsIdx]
            System.arraycopy(curFft, 0, curSpread, 0, HALF_FFT)
            for (k in 0..1022) {
                var m = curSpread[k]
                if (curSpread[k + 1] > m) m = curSpread[k + 1]
                if (curSpread[k + 2] > m) m = curSpread[k + 2]
                curSpread[k] = m
            }
            System.arraycopy(curSpread, 0, spreadCopy, 0, HALF_FFT)
            for (formerOffset in intArrayOf(1, 3, 6)) {
                val former = spreadOutputs[(spreadOutputsIdx - formerOffset) and 255]
                for (k in 0 until HALF_FFT) {
                    if (spreadCopy[k] > former[k]) {
                        former[k] = spreadCopy[k]
                    }
                }
            }
            spreadOutputsIdx = (spreadOutputsIdx + 1) and 255

            // 3. 2D 局部极大值星座点提取（严格对齐 SongRec do_peak_recognition）
            numSpreadFftsDone++
            if (numSpreadFftsDone >= 46) {
                val fftMinus46 = fftOutputs[(fftOutputsIdx - 46) and 255]
                val spreadMinus49 = spreadOutputs[(spreadOutputsIdx - 49) and 255]
                val fftPassNumber = numSpreadFftsDone - 46

                for (bin in 10..1014) {
                    val mag = fftMinus46[bin]
                    if (mag < 1.0f / 64.0f || mag < spreadMinus49[bin - 1]) continue

                    var maxNeighborIn49 = 0.0f
                    for (noff in FREQ_NEIGHBOR_OFFSETS) {
                        val v = spreadMinus49[bin + noff]
                        if (v > maxNeighborIn49) maxNeighborIn49 = v
                    }
                    if (mag <= maxNeighborIn49) continue

                    var maxNeighborOther = maxNeighborIn49
                    for (toff in TIME_NEIGHBOR_OFFSETS) {
                        val v = spreadOutputs[(spreadOutputsIdx + toff) and 255][bin - 1]
                        if (v > maxNeighborOther) maxNeighborOther = v
                    }
                    if (mag <= maxNeighborOther) continue

                    val peakMag = max(1.0 / 64.0, ln(mag.toDouble())) * 1477.3 + 6144.0
                    val peakBefore = max(1.0 / 64.0, ln(fftMinus46[bin - 1].toDouble())) * 1477.3 + 6144.0
                    val peakAfter = max(1.0 / 64.0, ln(fftMinus46[bin + 1].toDouble())) * 1477.3 + 6144.0

                    val variation1 = peakMag * 2.0 - peakBefore - peakAfter
                    if (variation1 <= 0.0) continue
                    val variation2 = (peakAfter - peakBefore) * 32.0 / variation1

                    val correctedBin = bin * 64 + variation2.toInt()
                    if (correctedBin <= 0 || correctedBin > 65535) continue

                    val freqHzInt = (correctedBin.toDouble() * (16000.0 / 2.0 / 1024.0 / 64.0)).toInt()
                    val bandIdx = when (freqHzInt) {
                        in 250..519 -> 0
                        in 520..1449 -> 1
                        in 1450..3499 -> 2
                        in 3500..5500 -> 3
                        else -> -1
                    }
                    if (bandIdx >= 0) {
                        bands[bandIdx].add(
                            FrequencyPeak(
                                fftPassNumber = fftPassNumber,
                                peakMagnitude = peakMag.toInt().coerceIn(0, 65535),
                                correctedPeakFrequencyBin = correctedBin
                            )
                        )
                    }
                }
            }

            pos += HOP_SIZE
        }

        val totalPeaks = bands.sumOf { it.size }
        Log.d(
            TAG,
            "generateSignaturePayload: samples=$totalSamples (trimmed=$trimmedStart), ffts=$numSpreadFftsDone, peaks=$totalPeaks"
        )
        if (totalPeaks < 6) return null

        val rawBytes = encodeSignatureBinary(totalSamples, bands)
        if (!verifySignatureBinary(rawBytes)) {
            Log.e(TAG, "encodeSignatureBinary failed self-verification!")
            return null
        }
        val b64 = Base64.encodeToString(rawBytes, Base64.NO_WRAP)
        val sampleMs = (totalSamples * 1000L / SAMPLE_RATE).toInt()
        return SignaturePayload(
            uri = "data:audio/vnd.shazam.sig;base64,$b64",
            sampleMs = sampleMs,
            trimmedStartSamples = trimmedStart,
            peakCount = totalPeaks
        )
    }

    fun generateSignatureUri(pcmSamples: ShortArray, sampleCount: Int = pcmSamples.size): Pair<String, Int>? {
        val payload = generateSignaturePayload(pcmSamples, sampleCount) ?: return null
        return Pair(payload.uri, payload.sampleMs)
    }

    private fun encodeSignatureBinary(
        totalSamples: Int,
        bands: Array<MutableList<FrequencyPeak>>
    ): ByteArray {
        val bandIds = intArrayOf(BAND_250_520, BAND_520_1450, BAND_1450_3500, BAND_3500_5500)
        val contentsOut = ByteArrayOutputStream()
        for (idx in bands.indices) {
            val peaks = bands[idx]
            if (peaks.isEmpty()) continue
            val bandBuf = ByteArrayOutputStream()
            var lastPass = 0
            for (p in peaks) {
                if (p.fftPassNumber - lastPass >= 255) {
                    bandBuf.write(0xFF)
                    writeIntLe(bandBuf, p.fftPassNumber)
                    lastPass = p.fftPassNumber
                }
                bandBuf.write((p.fftPassNumber - lastPass) and 0xFF)
                lastPass = p.fftPassNumber
                writeShortLe(bandBuf, p.peakMagnitude)
                writeShortLe(bandBuf, p.correctedPeakFrequencyBin)
            }
            val rawBandLen = bandBuf.size()
            while (bandBuf.size() % 4 != 0) {
                bandBuf.write(0)
            }
            val bandBytes = bandBuf.toByteArray()
            writeIntLe(contentsOut, bandIds[idx])
            writeIntLe(contentsOut, rawBandLen)
            contentsOut.write(bandBytes)
        }
        val contents = contentsOut.toByteArray()

        val totalLen = 48 + 8 + contents.size
        val sizeMinusHeader = totalLen - 48 // == contents.size + 8（首块 0x40000000 长度必须等于 buffer_size - 48）
        val buf = ByteBuffer.allocate(totalLen).order(ByteOrder.LITTLE_ENDIAN)
        buf.putInt(0xcafe2580.toInt()) // 0: magic1
        buf.putInt(0) // 4: crc32 placeholder
        buf.putInt(sizeMinusHeader) // 8: size_minus_header
        buf.putInt(0x94119c00.toInt()) // 12: magic2
        buf.putInt(0) // 16: void1[0]
        buf.putInt(0) // 20: void1[1]
        buf.putInt(0) // 24: void1[2]
        buf.putInt(3 shl 27) // 28: shifted_sample_rate_id (16000 Hz => 3)
        buf.putInt(0) // 32: void2[0]
        buf.putInt(0) // 36: void2[1]
        buf.putInt(totalSamples + (SAMPLE_RATE * 0.24f).toInt()) // 40: number_samples_plus_divided_sample_rate
        buf.putInt((15 shl 19) + 0x40000) // 44: fixed_value
        buf.putInt(0x40000000) // 48: outer TLV tag
        buf.putInt(sizeMinusHeader) // 52: outer TLV size (MUST be totalLen - 48)
        buf.put(contents)

        val bytes = buf.array()
        val crc = CRC32()
        crc.update(bytes, 8, bytes.size - 8)
        ByteBuffer.wrap(bytes, 4, 4).order(ByteOrder.LITTLE_ENDIAN).putInt(crc.value.toInt())
        return bytes
    }

    /**
     * 发送前二进制结构与 CRC32 自检，杜绝任何长度或字节序异常包发往服务端
     */
    fun verifySignatureBinary(bytes: ByteArray): Boolean {
        if (bytes.size <= 56) return false
        val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        val magic1 = bb.getInt(0)
        val expectedCrc = bb.getInt(4)
        val sizeMinusHeader = bb.getInt(8)
        val magic2 = bb.getInt(12)
        val outerTag = bb.getInt(48)
        val outerSize = bb.getInt(52)
        if (magic1 != 0xcafe2580.toInt() || magic2 != 0x94119c00.toInt()) return false
        if (sizeMinusHeader != bytes.size - 48) return false
        if (outerTag != 0x40000000 || outerSize != bytes.size - 48) return false
        val crc = CRC32()
        crc.update(bytes, 8, bytes.size - 8)
        return expectedCrc == crc.value.toInt()
    }

    private fun writeIntLe(out: ByteArrayOutputStream, v: Int) {
        out.write(v and 0xFF)
        out.write((v ushr 8) and 0xFF)
        out.write((v ushr 16) and 0xFF)
        out.write((v ushr 24) and 0xFF)
    }

    private fun writeShortLe(out: ByteArrayOutputStream, v: Int) {
        out.write(v and 0xFF)
        out.write((v ushr 8) and 0xFF)
    }

    private fun fftInPlace(re: FloatArray, im: FloatArray) {
        val n = re.size
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while ((j and bit) != 0) {
                j = j xor bit
                bit = bit shr 1
            }
            j = j xor bit
            if (i < j) {
                val tr = re[i]; re[i] = re[j]; re[j] = tr
                val ti = im[i]; im[i] = im[j]; im[j] = ti
            }
        }
        var len = 2
        while (len <= n) {
            val half = len shr 1
            val ang = (-2.0 * PI / len)
            val wLenR = cos(ang).toFloat()
            val wLenI = sin(ang).toFloat()
            var i = 0
            while (i < n) {
                var wR = 1.0f
                var wI = 0.0f
                for (k in 0 until half) {
                    val uR = re[i + k]
                    val uI = im[i + k]
                    val vR = re[i + k + half] * wR - im[i + k + half] * wI
                    val vI = re[i + k + half] * wI + im[i + k + half] * wR
                    re[i + k] = uR + vR
                    im[i + k] = uI + vI
                    re[i + k + half] = uR - vR
                    im[i + k + half] = uI - vI
                    val nextWR = wR * wLenR - wI * wLenI
                    wI = wR * wLenI + wI * wLenR
                    wR = nextWR
                }
                i += len
            }
            len = len shl 1
        }
    }

    fun recognizeSignature(signatureUri: String, sampleMs: Int): RecognitionMatch {
        // 优先使用 zh-CN/CN 获取中文译名与国内曲目元数据；若遇限流(429)或网络波动自动切 en/US 节点容灾重试
        val primary = recognizeSignatureOnce(signatureUri, sampleMs, "zh-CN", "CN")
        if (primary.matched || primary.error.isEmpty()) {
            return primary
        }
        Log.w(TAG, "Primary zh-CN endpoint error (${primary.error}), retrying via en/US fallback")
        return recognizeSignatureOnce(signatureUri, sampleMs, "en", "US")
    }

    private fun recognizeSignatureOnce(
        signatureUri: String,
        sampleMs: Int,
        language: String,
        country: String
    ): RecognitionMatch {
        return try {
            val uuid1 = UUID.randomUUID().toString().uppercase()
            val uuid2 = UUID.randomUUID().toString()
            val urlStr =
                "https://amp.shazam.com/discovery/v5/$language/$country/android/-/tag/$uuid1/$uuid2" +
                    "?sync=true&webv3=true&sampling=true&connected=&shazamapiversion=v3" +
                    "&sharehub=true&hubv5minorversion=v5.1&hidelb=true&video=v3"
            val nowMs = System.currentTimeMillis()
            val payload = JSONObject().apply {
                put(
                    "geolocation",
                    JSONObject().apply {
                        put("altitude", 300)
                        put("latitude", 45)
                        put("longitude", 2)
                    }
                )
                put(
                    "signature",
                    JSONObject().apply {
                        put("samplems", sampleMs)
                        put("timestamp", nowMs)
                        put("uri", signatureUri)
                    }
                )
                put("timestamp", nowMs)
                put("timezone", "Asia/Shanghai")
            }

            val ua = DALVIK_USER_AGENTS[(uaCounter.getAndIncrement() and 0x7FFFFFFF) % DALVIK_USER_AGENTS.size]
            val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 8000
                readTimeout = 8000
                doOutput = true
                useCaches = false
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("Content-Language", language.replace('-', '_'))
                setRequestProperty("User-Agent", ua)
            }

            val bodyBytes = payload.toString().toByteArray(Charsets.UTF_8)
            DataOutputStream(conn.outputStream).use { it.write(bodyBytes) }

            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val respText = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
            conn.disconnect()

            Log.d(TAG, "recognizeSignatureOnce($language/$country): http=$code, respLen=${respText.length}")
            if (code == 429) {
                return RecognitionMatch(matched = false, error = "识曲请求过于频繁，请稍候再试 (429)")
            }
            if (code !in 200..299 || respText.isEmpty()) {
                return RecognitionMatch(matched = false, error = "识曲服务响应异常 ($code)")
            }

            val root = JSONObject(respText)
            val matches = root.optJSONArray("matches")
            val track = root.optJSONObject("track")
            if (matches == null || matches.length() == 0 || track == null) {
                return RecognitionMatch(matched = false)
            }

            val firstMatch = matches.optJSONObject(0)
            val offsetSec = firstMatch?.optDouble("offset", -1.0)?.takeIf { !it.isNaN() && it >= 0.0 } ?: -1.0

            val title = track.optString("title", "").trim()
            val artist = track.optString("subtitle", "").trim()
            if (title.isEmpty()) {
                return RecognitionMatch(matched = false)
            }

            val images = track.optJSONObject("images")
            val coverUrl = images?.optString("coverarthq", "")?.takeIf { it.isNotEmpty() }
                ?: images?.optString("coverart", "")
                ?: ""

            var album = ""
            val sections = track.optJSONArray("sections")
            if (sections != null) {
                for (i in 0 until sections.length()) {
                    val sec = sections.optJSONObject(i) ?: continue
                    val meta = sec.optJSONArray("metadata") ?: continue
                    for (j in 0 until meta.length()) {
                        val m = meta.optJSONObject(j) ?: continue
                        val k = m.optString("title", "")
                        if (k.equals("Album", ignoreCase = true) || k.contains("专辑")) {
                            album = m.optString("text", "").trim()
                            break
                        }
                    }
                    if (album.isNotEmpty()) break
                }
            }

            Log.d(TAG, "recognizeSignature: MATCHED '$title' - '$artist' offsetSec=$offsetSec")
            RecognitionMatch(
                matched = true,
                title = title,
                artist = artist,
                album = album,
                coverUrl = coverUrl,
                shazamKey = track.optString("key", ""),
                offsetSec = offsetSec
            )
        } catch (e: Throwable) {
            Log.e(TAG, "recognizeSignatureOnce error", e)
            RecognitionMatch(matched = false, error = e.message ?: "网络识别异常")
        }
    }
}
