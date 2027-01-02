package com.xiangyue.daoyan.music

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt

/**
 * 享乐 Audio Engine V2.0 Media3 实时 PCM AudioProcessor：
 * - 拦截 ExoPlayer 解码后的立体声 PCM（16/24/32-bit int 或 32-bit float）
 * - 内部全程在复用堆外 DirectByteBuffer 中以 32-bit Float 零拷贝送入 C++20 NativeDspEngine 运算与计量
 * - 输出标准 PCM_16BIT，100% 兼容 Media3 下游 SonicAudioProcessor（倍速/升降调）与全部 AudioTrack 链路
 */
@OptIn(UnstableApi::class)
class XiangYueAudioProcessor(
    private val dspEngine: NativeDspEngine,
    private val silenceTrimEngine: SilenceTrimEngine? = null
) : BaseAudioProcessor() {

    private var sourceEncoding: Int = C.ENCODING_INVALID
    private var configuredSampleRate: Int = 48000
    private var floatWorkBuf: ByteBuffer = ByteBuffer.allocateDirect(0).order(ByteOrder.nativeOrder())

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.channelCount != 2 || inputAudioFormat.sampleRate <= 0) {
            return AudioProcessor.AudioFormat.NOT_SET
        }
        val enc = inputAudioFormat.encoding
        val supported = enc == C.ENCODING_PCM_16BIT ||
            enc == C.ENCODING_PCM_24BIT ||
            enc == C.ENCODING_PCM_32BIT ||
            enc == C.ENCODING_PCM_FLOAT
        if (!supported) {
            return AudioProcessor.AudioFormat.NOT_SET
        }
        sourceEncoding = enc
        configuredSampleRate = inputAudioFormat.sampleRate
        dspEngine.onPcmHookConfigured(inputAudioFormat.sampleRate)
        // Media3 DefaultAudioProcessorChain 下游的 SonicAudioProcessor 仅接受 PCM_16BIT，
        // 故内部全程 32-bit Float 运算后输出标准 PCM_16BIT，彻底避免 UnhandledAudioFormatException(encoding=4)
        return AudioProcessor.AudioFormat(
            inputAudioFormat.sampleRate,
            2,
            C.ENCODING_PCM_16BIT
        )
    }

    private fun ensureFloatWorkBuffer(requiredBytes: Int): ByteBuffer {
        if (floatWorkBuf.capacity() < requiredBytes) {
            floatWorkBuf = ByteBuffer.allocateDirect(requiredBytes).order(ByteOrder.nativeOrder())
        }
        floatWorkBuf.clear()
        return floatWorkBuf
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining <= 0) return

        val bytesPerSample = when (sourceEncoding) {
            C.ENCODING_PCM_16BIT -> 2
            C.ENCODING_PCM_24BIT -> 3
            C.ENCODING_PCM_32BIT, C.ENCODING_PCM_FLOAT -> 4
            else -> return
        }
        val bytesPerFrame = bytesPerSample * 2
        val frameCount = remaining / bytesPerFrame
        if (frameCount <= 0) return

        val workBuf = ensureFloatWorkBuffer(frameCount * 2 * 4)

        var pos = inputBuffer.position()
        val endPos = pos + frameCount * bytesPerFrame

        when (sourceEncoding) {
            C.ENCODING_PCM_16BIT -> {
                val scale = 1.0f / 32768.0f
                while (pos < endPos) {
                    workBuf.putFloat(inputBuffer.getShort(pos) * scale)
                    workBuf.putFloat(inputBuffer.getShort(pos + 2) * scale)
                    pos += 4
                }
            }
            C.ENCODING_PCM_24BIT -> {
                val scale = 1.0f / 8388608.0f
                while (pos < endPos) {
                    workBuf.putFloat(readInt24Le(inputBuffer, pos) * scale)
                    workBuf.putFloat(readInt24Le(inputBuffer, pos + 3) * scale)
                    pos += 6
                }
            }
            C.ENCODING_PCM_32BIT -> {
                val scale = 1.0f / 2147483648.0f
                while (pos < endPos) {
                    workBuf.putFloat(inputBuffer.getInt(pos) * scale)
                    workBuf.putFloat(inputBuffer.getInt(pos + 4) * scale)
                    pos += 8
                }
            }
            C.ENCODING_PCM_FLOAT -> {
                while (pos < endPos) {
                    workBuf.putFloat(inputBuffer.getFloat(pos))
                    workBuf.putFloat(inputBuffer.getFloat(pos + 4))
                    pos += 8
                }
            }
        }

        inputBuffer.position(endPos)
        workBuf.flip()

        // 零拷贝送入 C++20 32-bit Float DSP 核心原地处理（或透明只读计量）
        dspEngine.processDirectFloatBuffer(workBuf, frameCount)
        // 零拷贝同步回调静音检测引擎（仅在开启「智能跳过片头片尾静音」时轻量计算 RMS dBFS）
        silenceTrimEngine?.onFloatPcmBuffer(workBuf, frameCount, configuredSampleRate)

        // 输出标准 PCM_16BIT 供下游 SonicAudioProcessor / AudioTrack 消费
        val outBuf = replaceOutputBuffer(frameCount * 2 * 2)
        val totalSamples = frameCount * 2
        for (i in 0 until totalSamples) {
            val f = workBuf.getFloat(i * 4).coerceIn(-1.0f, 1.0f)
            val s = (f * 32767.0f).roundToInt().coerceIn(-32768, 32767).toShort()
            outBuf.putShort(s)
        }
        outBuf.flip()
    }

    private fun readInt24Le(buf: ByteBuffer, offset: Int): Int {
        val b0 = buf.get(offset).toInt() and 0xFF
        val b1 = buf.get(offset + 1).toInt() and 0xFF
        val b2 = buf.get(offset + 2).toInt() and 0xFF
        var v = b0 or (b1 shl 8) or (b2 shl 16)
        if ((v and 0x800000) != 0) v = v or -0x1000000
        return v
    }

    override fun onFlush() {
        dspEngine.resetState()
        silenceTrimEngine?.onAudioFlush()
    }

    override fun onReset() {
        dspEngine.resetState()
        silenceTrimEngine?.onAudioFlush()
        sourceEncoding = C.ENCODING_INVALID
    }
}
