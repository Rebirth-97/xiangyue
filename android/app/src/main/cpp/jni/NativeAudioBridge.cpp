#include <jni.h>
#include <cstdint>
#include "XiangYueDspCore.h"

using xiangyue::XiangYueDspCore;

extern "C" {

JNIEXPORT jlong JNICALL
Java_com_xiangyue_daoyan_music_NativeDspEngine_nativeCreate(
    JNIEnv*,
    jobject,
    jfloat sampleRate
) {
    auto* core = new XiangYueDspCore(sampleRate);
    return reinterpret_cast<jlong>(core);
}

JNIEXPORT void JNICALL
Java_com_xiangyue_daoyan_music_NativeDspEngine_nativeDestroy(
    JNIEnv*,
    jobject,
    jlong handle
) {
    if (handle != 0) {
        auto* core = reinterpret_cast<XiangYueDspCore*>(handle);
        delete core;
    }
}

JNIEXPORT void JNICALL
Java_com_xiangyue_daoyan_music_NativeDspEngine_nativeSetSampleRate(
    JNIEnv*,
    jobject,
    jlong handle,
    jfloat sampleRate
) {
    if (handle == 0) return;
    auto* core = reinterpret_cast<XiangYueDspCore*>(handle);
    core->setSampleRate(sampleRate);
}

JNIEXPORT void JNICALL
Java_com_xiangyue_daoyan_music_NativeDspEngine_nativeReset(
    JNIEnv*,
    jobject,
    jlong handle
) {
    if (handle == 0) return;
    auto* core = reinterpret_cast<XiangYueDspCore*>(handle);
    core->requestReset();
}

JNIEXPORT void JNICALL
Java_com_xiangyue_daoyan_music_NativeDspEngine_nativeSetMetersEnabled(
    JNIEnv*,
    jobject,
    jlong handle,
    jboolean enabled
) {
    if (handle == 0) return;
    auto* core = reinterpret_cast<XiangYueDspCore*>(handle);
    core->setMetersEnabled(enabled == JNI_TRUE);
}

JNIEXPORT void JNICALL
Java_com_xiangyue_daoyan_music_NativeDspEngine_nativeSetParams(
    JNIEnv* env,
    jobject,
    jlong handle,
    jfloatArray gains20,
    jfloat preAmpDb,
    jfloat tubeWarmth,
    jfloat airExciter,
    jfloat limiterCeilingDb,
    jboolean limiterEnabled,
    jfloat channelBalance
) {
    if (handle == 0) return;
    auto* core = reinterpret_cast<XiangYueDspCore*>(handle);
    jfloat* elems = nullptr;
    if (gains20 != nullptr && env->GetArrayLength(gains20) >= xiangyue::kEqBands) {
        elems = env->GetFloatArrayElements(gains20, nullptr);
    }
    core->setParams(
        elems,
        preAmpDb,
        tubeWarmth,
        airExciter,
        limiterCeilingDb,
        limiterEnabled == JNI_TRUE,
        channelBalance
    );
    if (elems != nullptr) {
        env->ReleaseFloatArrayElements(gains20, elems, JNI_ABORT);
    }
}

JNIEXPORT jboolean JNICALL
Java_com_xiangyue_daoyan_music_NativeDspEngine_nativeLoadImpulseResponse(
    JNIEnv* env,
    jobject,
    jlong handle,
    jfloatArray leftIr,
    jfloatArray rightIr,
    jfloat wetMix
) {
    if (handle == 0 || leftIr == nullptr) return JNI_FALSE;
    auto* core = reinterpret_cast<XiangYueDspCore*>(handle);
    const jsize len = env->GetArrayLength(leftIr);
    jfloat* lPtr = env->GetFloatArrayElements(leftIr, nullptr);
    jfloat* rPtr = (rightIr != nullptr && env->GetArrayLength(rightIr) >= len)
        ? env->GetFloatArrayElements(rightIr, nullptr)
        : nullptr;
    const bool ok = core->loadImpulseResponse(lPtr, rPtr, static_cast<int>(len), wetMix);
    if (rPtr != nullptr) env->ReleaseFloatArrayElements(rightIr, rPtr, JNI_ABORT);
    if (lPtr != nullptr) env->ReleaseFloatArrayElements(leftIr, lPtr, JNI_ABORT);
    return ok ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT void JNICALL
Java_com_xiangyue_daoyan_music_NativeDspEngine_nativeClearImpulseResponse(
    JNIEnv*,
    jobject,
    jlong handle
) {
    if (handle == 0) return;
    auto* core = reinterpret_cast<XiangYueDspCore*>(handle);
    core->clearImpulseResponse();
}

JNIEXPORT void JNICALL
Java_com_xiangyue_daoyan_music_NativeDspEngine_nativeProcessInterleaved(
    JNIEnv* env,
    jobject,
    jlong handle,
    jfloatArray pcmBuffer,
    jint frameCount,
    jboolean bypassDsp
) {
    if (handle == 0 || pcmBuffer == nullptr || frameCount <= 0) return;
    auto* core = reinterpret_cast<XiangYueDspCore*>(handle);
    if (env->GetArrayLength(pcmBuffer) < frameCount * 2) return;
    jfloat* data = env->GetFloatArrayElements(pcmBuffer, nullptr);
    if (data != nullptr) {
        core->processInterleaved(data, frameCount, bypassDsp == JNI_TRUE);
        env->ReleaseFloatArrayElements(pcmBuffer, data, 0);
    }
}

JNIEXPORT void JNICALL
Java_com_xiangyue_daoyan_music_NativeDspEngine_nativeProcessDirectBuffer(
    JNIEnv* env,
    jobject,
    jlong handle,
    jobject directFloatBuf,
    jint frameCount,
    jboolean bypassDsp
) {
    if (handle == 0 || directFloatBuf == nullptr || frameCount <= 0) return;
    auto* ptr = static_cast<float*>(env->GetDirectBufferAddress(directFloatBuf));
    const jlong capBytes = env->GetDirectBufferCapacity(directFloatBuf);
    const jlong requiredBytes = static_cast<jlong>(frameCount) * 2 * static_cast<jlong>(sizeof(float));
    if (ptr == nullptr || capBytes < requiredBytes) return;
    auto* core = reinterpret_cast<XiangYueDspCore*>(handle);
    core->processInterleaved(ptr, frameCount, bypassDsp == JNI_TRUE);
}

JNIEXPORT jfloatArray JNICALL
Java_com_xiangyue_daoyan_music_NativeDspEngine_nativeGetMeters(
    JNIEnv* env,
    jobject,
    jlong handle
) {
    jfloatArray out = env->NewFloatArray(6);
    if (out == nullptr) return nullptr;
    float vals[6] = {-96.f, -96.f, -96.f, -70.f, 1.f, 0.f};
    if (handle != 0) {
        auto* core = reinterpret_cast<XiangYueDspCore*>(handle);
        const auto m = core->getMeters();
        vals[0] = m.peakLDb;
        vals[1] = m.peakRDb;
        vals[2] = m.truePeakDbtp;
        vals[3] = m.shortTermLufs;
        vals[4] = m.stereoCorrelation;
        vals[5] = m.limiterGrDb;
    }
    env->SetFloatArrayRegion(out, 0, 6, vals);
    return out;
}

} // extern "C"
