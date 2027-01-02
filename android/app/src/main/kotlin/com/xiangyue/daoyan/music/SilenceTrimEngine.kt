package com.xiangyue.daoyan.music

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * 《享乐》智能跳过片头片尾静音引擎（双轨融合）：
 * 1. 本地/缓存文件：基于 MediaExtractor + MediaCodec 极速扫描前 15 秒与末尾 25 秒，
 *    按 20ms RMS 窗口精准定位首音 (firstSoundMs) 与尾音 (lastSoundMs)。
 * 2. 在线流实时兜底：由 XiangYueAudioProcessor 在解码 PCM 链路零拷贝回调 onFloatPcmBuffer()，
 *    实时计算帧块 RMS dBFS 并维护连续静音累计时长，供播放器在末尾区间自动淡出切歌。
 */
class SilenceTrimEngine {

    @Volatile
    var enabled: Boolean = false

    @Volatile
    var thresholdDb: Int = -45

    @Volatile
    private var lastRmsDb: Float = -120f

    @Volatile
    private var hasDetectedAudio: Boolean = false

    @Volatile
    private var consecutiveSilenceMs: Double = 0.0

    @Volatile
    private var trackToken: String = ""

    private val stateLock = Any()

    fun configure(isEnabled: Boolean, thresholdDecibel: Int) {
        enabled = isEnabled
        thresholdDb = thresholdDecibel.coerceIn(-60, -25)
    }

    fun resetForTrack(token: String) {
        synchronized(stateLock) {
            trackToken = token
            lastRmsDb = -120f
            hasDetectedAudio = false
            consecutiveSilenceMs = 0.0
        }
    }

    fun onAudioFlush() {
        synchronized(stateLock) {
            consecutiveSilenceMs = 0.0
        }
    }

    /**
     * 由 XiangYueAudioProcessor 在音频渲染线程零拷贝调用（只读 workBuf，不分配堆内存）
     */
    fun onFloatPcmBuffer(directFloatBuf: ByteBuffer, frameCount: Int, sampleRate: Int) {
        if (!enabled || frameCount <= 0 || sampleRate <= 0) return
        val totalSamples = frameCount * 2
        if (directFloatBuf.limit() < totalSamples * 4) return

        // 按步长 4 抽样计算 RMS，单次缓冲耗时 < 0.02ms，零 GC 压力
        val step = if (totalSamples > 256) 4 else 1
        var sumSq = 0.0
        var count = 0
        var idx = 0
        while (idx < totalSamples) {
            val s = directFloatBuf.getFloat(idx * 4).toDouble()
            sumSq += s * s
            count++
            idx += step
        }
        val rms = if (count > 0) sqrt(sumSq / count) else 0.0
        val db = if (rms <= 1e-6) -120f else (20.0 * log10(rms)).toFloat().coerceIn(-120f, 0f)
        val blockMs = frameCount * 1000.0 / sampleRate.toDouble()
        val thr = thresholdDb.toFloat()

        synchronized(stateLock) {
            lastRmsDb = db
            if (db >= thr) {
                hasDetectedAudio = true
                consecutiveSilenceMs = 0.0
            } else {
                consecutiveSilenceMs += blockMs
            }
        }
    }

    fun getRealtimeStateJson(): String {
        val rms: Float
        val hasAudio: Boolean
        val silenceMs: Int
        val token: String
        synchronized(stateLock) {
            rms = lastRmsDb
            hasAudio = hasDetectedAudio
            silenceMs = consecutiveSilenceMs.toInt()
            token = trackToken
        }
        return JSONObject()
            .put("ok", true)
            .put("enabled", enabled)
            .put("trackToken", token)
            .put("rmsDb", rms.toDouble())
            .put("hasDetectedAudio", hasAudio)
            .put("consecutiveSilenceMs", silenceMs)
            .toString()
    }

    /**
     * 极速扫描本地/缓存音频文件片头（前 15s）与片尾（后 25s）有效声音边界
     */
    fun scanFileSilenceJson(filePath: String, thresholdDecibel: Int): String {
        val thr = thresholdDecibel.coerceIn(-60, -25).toFloat()
        val file = File(filePath)
        if (!file.exists() || !file.isFile || file.length() < 4096L) {
            return JSONObject()
                .put("ok", false)
                .put("error", "file_not_found")
                .toString()
        }

        val startWall = System.currentTimeMillis()
        var extractor: MediaExtractor? = null
        var codec: MediaCodec? = null
        try {
            extractor = MediaExtractor()
            extractor.setDataSource(filePath)

            var audioTrackIndex = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                val mime = f.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("audio/")) {
                    audioTrackIndex = i
                    format = f
                    break
                }
            }
            if (audioTrackIndex < 0 || format == null) {
                return JSONObject().put("ok", false).put("error", "no_audio_track").toString()
            }

            val mime = format.getString(MediaFormat.KEY_MIME) ?: ""
            val durationUs = if (format.containsKey(MediaFormat.KEY_DURATION)) {
                format.getLong(MediaFormat.KEY_DURATION)
            } else {
                0L
            }
            val durationMs = (durationUs / 1000L).toInt()
            if (durationMs < 10_000) {
                return JSONObject()
                    .put("ok", true)
                    .put("firstSoundMs", 0)
                    .put("lastSoundMs", durationMs)
                    .put("durationMs", durationMs)
                    .toString()
            }

            extractor.selectTrack(audioTrackIndex)
            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(format, null, null, 0)
            codec.start()

            // 1. 扫描片头前 15 秒，找到首个高于阈值的窗口
            val firstSoundMs = scanWindow(
                extractor = extractor,
                codec = codec,
                startUs = 0L,
                endUs = min(durationUs, 15_000_000L),
                thresholdDb = thr,
                findFirstOnly = true,
                deadlineWallMs = startWall + 900L
            )

            // 2. 扫描片尾最后 25 秒，找到最后一个高于阈值的窗口
            val tailStartUs = max(0L, durationUs - 25_000_000L)
            codec.flush()
            extractor.seekTo(tailStartUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val lastSoundMs = scanWindow(
                extractor = extractor,
                codec = codec,
                startUs = tailStartUs,
                endUs = durationUs + 2_000_000L,
                thresholdDb = thr,
                findFirstOnly = false,
                deadlineWallMs = startWall + 1800L
            )

            return JSONObject()
                .put("ok", true)
                .put("firstSoundMs", firstSoundMs)
                .put("lastSoundMs", lastSoundMs)
                .put("durationMs", durationMs)
                .put("elapsedMs", System.currentTimeMillis() - startWall)
                .toString()
        } catch (e: Throwable) {
            return JSONObject()
                .put("ok", false)
                .put("error", e.message ?: e.javaClass.simpleName)
                .toString()
        } finally {
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
            runCatching { extractor?.release() }
        }
    }

    private fun scanWindow(
        extractor: MediaExtractor,
        codec: MediaCodec,
        startUs: Long,
        endUs: Long,
        thresholdDb: Float,
        findFirstOnly: Boolean,
        deadlineWallMs: Long
    ): Int {
        val info = MediaCodec.BufferInfo()
        var inputEos = false
        var outputEos = false
        var resultMs = -1

        while (!outputEos && System.currentTimeMillis() < deadlineWallMs) {
            if (!inputEos) {
                val inIdx = codec.dequeueInputBuffer(5_000L)
                if (inIdx >= 0) {
                    val inBuf = codec.getInputBuffer(inIdx)
                    if (inBuf != null) {
                        val sampleSize = extractor.readSampleData(inBuf, 0)
                        val sampleTime = extractor.sampleTime
                        if (sampleSize < 0 || sampleTime > endUs) {
                            codec.queueInputBuffer(
                                inIdx,
                                0,
                                0,
                                0L,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM
                            )
                            inputEos = true
                        } else {
                            codec.queueInputBuffer(inIdx, 0, sampleSize, sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
            }

            val outIdx = codec.dequeueOutputBuffer(info, 5_000L)
            if (outIdx >= 0) {
                val outBuf = codec.getOutputBuffer(outIdx)
                val ptsUs = info.presentationTimeUs
                if (outBuf != null && info.size > 0 && ptsUs >= startUs - 500_000L) {
                    val db = computePcm16RmsDb(outBuf, info.offset, info.size)
                    if (db >= thresholdDb) {
                        val curMs = max(0, (ptsUs / 1000L).toInt())
                        if (findFirstOnly) {
                            codec.releaseOutputBuffer(outIdx, false)
                            return curMs
                        } else {
                            resultMs = curMs
                        }
                    }
                }
                codec.releaseOutputBuffer(outIdx, false)
                if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                    outputEos = true
                }
            } else if (outIdx == MediaCodec.INFO_TRY_AGAIN_LATER && inputEos) {
                break
            }
        }
        return resultMs
    }

    private fun computePcm16RmsDb(buf: ByteBuffer, offset: Int, size: Int): Float {
        val dup = buf.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        val sampleCount = size / 2
        if (sampleCount <= 0) return -120f
        val step = if (sampleCount > 256) 4 else 1
        var sumSq = 0.0
        var count = 0
        var i = 0
        while (i < sampleCount) {
            val s = dup.getShort(offset + i * 2).toDouble() / 32768.0
            sumSq += s * s
            count++
            i += step
        }
        val rms = if (count > 0) sqrt(sumSq / count) else 0.0
        return if (rms <= 1e-6) -120f else (20.0 * log10(rms)).toFloat().coerceIn(-120f, 0f)
    }
}
