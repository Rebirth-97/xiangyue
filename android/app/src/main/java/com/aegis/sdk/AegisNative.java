package com.aegis.sdk;

/**
 * Aegis 网络加密引擎 JNI 入口（声明与官方 libAegisSDK.so 导出签名完全一致）。
 * 运行库打包在本应用 jniLibs/arm64-v8a 下，在享乐自身进程内完成 C= 加密，不依赖任何外部 App 或注入。
 */
public class AegisNative {

    public interface AegisTrackingListener {
        void onTrack(String str, String str2);
    }

    static {
        try {
            System.loadLibrary("AegisSDK");
        } catch (Throwable ignored) {
            // 32 位 armeabi-v7a 设备无 arm64-v8a 原生库时安全降级，避免 UnsatisfiedLinkError
        }
    }

    public static native void destroyEngine();

    public static native String encrypt(String str);

    public static native int initializeEngine(
            String str, String str2, String str3, String str4,
            String str5, String str6, Object obj, int i
    );

    public static native int onNetworkResponse(long j, int i, String str);

    public static native void setSession(String str, String str2);

    public static native void setTrackingListener(AegisTrackingListener aegisTrackingListener);

    public static native int updatePublicKey(boolean z);
}
