package com.ryanheise.just_audio;

import android.media.AudioDeviceInfo;
import android.os.Build;
import android.os.Handler;
import androidx.annotation.Nullable;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.exoplayer.ExoPlayer;
import java.util.concurrent.CopyOnWriteArraySet;

/**
 * 享乐 Audio Engine V2.0 解耦桥接：
 * 1. 允许宿主 App 在不产生 Gradle 循环依赖的前提下，向 just_audio / Media3 DefaultAudioSink 注入自定义实时 PCM AudioProcessor；
 * 2. 支持 USB DAC 独占源码直通：定向路由首选音频输出设备（AudioDeviceInfo）、控制 Float/高解析直通与旁路内置 16-bit 处理器、以及透出当前音轨原生采样率。
 */
public final class JustAudioPcmHook {

    public interface ProcessorFactory {
        @Nullable
        AudioProcessor create();
    }

    public interface AudioFormatListener {
        void onInputAudioFormat(int sampleRate, int channelCount, int pcmEncoding);
    }

    private static volatile ProcessorFactory sFactory = null;
    private static volatile boolean sDisableSpatialization = true;
    private static volatile boolean sUsbBitPerfectPassthrough = false;
    private static volatile boolean sEnableFloatOutput = false;
    @Nullable
    private static volatile AudioDeviceInfo sPreferredAudioDevice = null;
    @Nullable
    private static volatile AudioFormatListener sAudioFormatListener = null;
    private static final CopyOnWriteArraySet<ExoPlayer> sActivePlayers = new CopyOnWriteArraySet<>();

    private JustAudioPcmHook() {}

    public static void setProcessorFactory(@Nullable ProcessorFactory factory) {
        sFactory = factory;
    }

    @Nullable
    public static AudioProcessor createProcessor() {
        if (sUsbBitPerfectPassthrough) {
            return null;
        }
        ProcessorFactory f = sFactory;
        return f != null ? f.create() : null;
    }

    public static void setDisableSpatialization(boolean disable) {
        sDisableSpatialization = disable;
    }

    public static boolean isDisableSpatialization() {
        return sDisableSpatialization;
    }

    public static void setUsbBitPerfectPassthrough(boolean enabled) {
        sUsbBitPerfectPassthrough = enabled;
    }

    public static boolean isUsbBitPerfectPassthrough() {
        return sUsbBitPerfectPassthrough;
    }

    public static void setEnableFloatOutput(boolean enabled) {
        sEnableFloatOutput = enabled;
    }

    public static boolean isEnableFloatOutput() {
        return sEnableFloatOutput;
    }

    public static void setAudioFormatListener(@Nullable AudioFormatListener listener) {
        sAudioFormatListener = listener;
    }

    public static void notifyAudioFormat(int sampleRate, int channelCount, int pcmEncoding) {
        AudioFormatListener listener = sAudioFormatListener;
        if (listener != null && sampleRate > 0) {
            try {
                listener.onInputAudioFormat(sampleRate, channelCount, pcmEncoding);
            } catch (Throwable ignored) {}
        }
    }

    public static void registerPlayer(@Nullable ExoPlayer player) {
        if (player == null) return;
        sActivePlayers.add(player);
        AudioDeviceInfo device = sPreferredAudioDevice;
        if (device != null) {
            applyPreferredDeviceToPlayer(player, device);
        }
    }

    public static void unregisterPlayer(@Nullable ExoPlayer player) {
        if (player == null) return;
        sActivePlayers.remove(player);
    }

    public static void setPreferredAudioDevice(@Nullable AudioDeviceInfo device) {
        sPreferredAudioDevice = device;
        for (ExoPlayer player : sActivePlayers) {
            applyPreferredDeviceToPlayer(player, device);
        }
    }

    @Nullable
    public static AudioDeviceInfo getPreferredAudioDevice() {
        return sPreferredAudioDevice;
    }

    private static void applyPreferredDeviceToPlayer(final ExoPlayer player, @Nullable final AudioDeviceInfo device) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return;
        try {
            Handler playerHandler = new Handler(player.getApplicationLooper());
            playerHandler.post(() -> {
                try {
                    player.setPreferredAudioDevice(device);
                } catch (Throwable ignored) {}
            });
        } catch (Throwable ignored) {}
    }
}
