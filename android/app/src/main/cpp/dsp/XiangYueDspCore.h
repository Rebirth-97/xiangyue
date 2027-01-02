#pragma once

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>

namespace xiangyue {

static constexpr int kEqBands = 20;
static constexpr int kMaxIrTaps = 4096;
static constexpr float kPi = 3.14159265358979323846f;
static constexpr float kEq20Freqs[kEqBands] = {
    25.f, 40.f, 63.f, 100.f, 160.f, 250.f, 400.f, 630.f, 1000.f, 1600.f,
    2500.f, 3500.f, 5000.f, 6300.f, 8000.f, 10000.f, 12500.f, 14500.f, 16500.f, 19000.f
};

struct Biquad {
    float b0 = 1.f, b1 = 0.f, b2 = 0.f, a1 = 0.f, a2 = 0.f;
    float z1 = 0.f, z2 = 0.f;

    void reset() {
        z1 = 0.f;
        z2 = 0.f;
    }

    void setPeaking(float fs, float fc, float gainDb, float q = 1.414f) {
        if (std::fabs(gainDb) < 0.01f || fc >= fs * 0.48f) {
            b0 = 1.f; b1 = 0.f; b2 = 0.f; a1 = 0.f; a2 = 0.f;
            return;
        }
        const float w0 = 2.f * kPi * fc / fs;
        const float cosW0 = std::cos(w0);
        const float sinW0 = std::sin(w0);
        const float A = std::pow(10.f, gainDb / 40.f);
        const float alpha = sinW0 / (2.f * q);
        const float a0 = 1.f + alpha / A;
        const float invA0 = 1.f / a0;
        b0 = (1.f + alpha * A) * invA0;
        b1 = (-2.f * cosW0) * invA0;
        b2 = (1.f - alpha * A) * invA0;
        a1 = (-2.f * cosW0) * invA0;
        a2 = (1.f - alpha / A) * invA0;
    }

    inline float process(float x) {
        const float y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        if (std::fabs(z1) < 1e-20f) z1 = 0.f;
        if (std::fabs(z2) < 1e-20f) z2 = 0.f;
        return y;
    }

    // 计算当前二阶滤波器在归一化角频率 w 处的真实幅值响应 |H(e^{jw})|
    float magnitudeAt(float w) const {
        const float cw = std::cos(w);
        const float sw = std::sin(w);
        const float c2w = std::cos(2.f * w);
        const float s2w = std::sin(2.f * w);
        const float numRe = b0 + b1 * cw + b2 * c2w;
        const float numIm = -(b1 * sw + b2 * s2w);
        const float denRe = 1.f + a1 * cw + a2 * c2w;
        const float denIm = -(a1 * sw + a2 * s2w);
        const float numMag2 = numRe * numRe + numIm * numIm;
        const float denMag2 = std::max(1e-12f, denRe * denRe + denIm * denIm);
        return std::sqrt(numMag2 / denMag2);
    }
};

struct DspMeters {
    float peakLDb = -96.f;
    float peakRDb = -96.f;
    float truePeakDbtp = -96.f;
    float shortTermLufs = -70.f;
    float stereoCorrelation = 1.f;
    float limiterGrDb = 0.f;
};

struct DspParamBlock {
    std::array<float, kEqBands> gains20{};
    float preAmpDb = 0.f;
    float tubeWarmth = 0.f;
    float airExciter = 0.f;
    float limiterCeilingDb = -2.f;
    float channelBalance = 0.f;
    bool limiterEnabled = true;
};

class XiangYueDspCore {
public:
    explicit XiangYueDspCore(float sampleRate = 48000.f)
        : sampleRate_(std::clamp(sampleRate, 8000.f, 384000.f)),
          pendingSampleRate_(sampleRate_) {
        resetInternal();
        rebuildFiltersLocked();
    }

    void requestReset() {
        pendingReset_.store(true, std::memory_order_release);
    }

    void setMetersEnabled(bool enabled) {
        metersEnabled_.store(enabled, std::memory_order_release);
        if (!enabled) {
            meterPeakLDb_.store(-96.f, std::memory_order_relaxed);
            meterPeakRDb_.store(-96.f, std::memory_order_relaxed);
            meterTruePeakDbtp_.store(-96.f, std::memory_order_relaxed);
            meterLufs_.store(-70.f, std::memory_order_relaxed);
            meterCorr_.store(1.f, std::memory_order_relaxed);
            meterGrDb_.store(0.f, std::memory_order_relaxed);
        }
    }

    void setSampleRate(float sampleRate) {
        const float clamped = std::clamp(sampleRate, 8000.f, 384000.f);
        pendingSampleRate_.store(clamped, std::memory_order_relaxed);
        pendingSampleRateSeq_.fetch_add(1, std::memory_order_release);
    }

    void setParams(
        const float* gains20,
        float preAmpDb,
        float tubeWarmth,
        float airExciter,
        float limiterCeilingDb,
        bool limiterEnabled,
        float channelBalance = 0.f
    ) {
        while (paramLock_.test_and_set(std::memory_order_acquire)) {}
        if (gains20 != nullptr) {
            for (int i = 0; i < kEqBands; ++i) {
                stagingParams_.gains20[i] = std::clamp(gains20[i], -16.f, 16.f);
            }
        }
        stagingParams_.preAmpDb = std::clamp(preAmpDb, -18.f, 12.f);
        stagingParams_.tubeWarmth = std::clamp(tubeWarmth, 0.f, 1.f);
        stagingParams_.airExciter = std::clamp(airExciter, 0.f, 1.f);
        stagingParams_.limiterCeilingDb = std::clamp(limiterCeilingDb, -8.f, -0.1f);
        stagingParams_.limiterEnabled = limiterEnabled;
        stagingParams_.channelBalance = std::clamp(channelBalance, -1.f, 1.f);
        pendingParamSeq_.fetch_add(1, std::memory_order_release);
        paramLock_.clear(std::memory_order_release);
    }

    bool loadImpulseResponse(const float* leftIr, const float* rightIr, int tapCount, float wetMix) {
        if (leftIr == nullptr || tapCount <= 0) {
            clearImpulseResponse();
            return false;
        }
        while (irLock_.test_and_set(std::memory_order_acquire)) {}
        const int n = std::min(tapCount, kMaxIrTaps);
        irTaps_ = n;
        irWet_ = std::clamp(wetMix, 0.f, 1.f);

        double energy = 0.0;
        for (int i = 0; i < n; ++i) {
            const float l = leftIr[i];
            const float r = rightIr ? rightIr[i] : l;
            energy += 0.5 * (double(l) * l + double(r) * r);
        }
        const float norm = energy > 1e-9 ? static_cast<float>(1.0 / std::sqrt(energy)) : 1.f;
        for (int i = 0; i < n; ++i) {
            irKernel_[0][i] = leftIr[i] * norm;
            irKernel_[1][i] = (rightIr ? rightIr[i] : leftIr[i]) * norm;
        }
        for (int ch = 0; ch < 2; ++ch) {
            std::fill(irHistory_[ch].begin(), irHistory_[ch].end(), 0.f);
        }
        irWritePos_ = 0;
        irActive_ = true;
        irLock_.clear(std::memory_order_release);
        return true;
    }

    void clearImpulseResponse() {
        while (irLock_.test_and_set(std::memory_order_acquire)) {}
        irActive_ = false;
        irTaps_ = 0;
        irWet_ = 0.f;
        irLock_.clear(std::memory_order_release);
    }

    bool isIrLoaded() const { return irActive_ && irTaps_ > 0; }
    int irTapCount() const { return irTaps_; }

    void processInterleaved(float* interleaved, int frameCount, bool bypassDsp = false) {
        if (interleaved == nullptr || frameCount <= 0) return;

        if (pendingReset_.exchange(false, std::memory_order_acq_rel)) {
            resetInternal();
        }

        const uint32_t srSeq = pendingSampleRateSeq_.load(std::memory_order_acquire);
        bool needRebuild = false;
        if (srSeq != appliedSampleRateSeq_) {
            sampleRate_ = pendingSampleRate_.load(std::memory_order_relaxed);
            appliedSampleRateSeq_ = srSeq;
            needRebuild = true;
        }

        const uint32_t pSeq = pendingParamSeq_.load(std::memory_order_acquire);
        if (pSeq != appliedParamSeq_) {
            if (!paramLock_.test_and_set(std::memory_order_acquire)) {
                activeParams_ = stagingParams_;
                appliedParamSeq_ = pSeq;
                paramLock_.clear(std::memory_order_release);
                needRebuild = true;
            }
        }

        if (needRebuild) {
            rebuildFiltersLocked();
        }

        float blockPeakL = 0.f;
        float blockPeakR = 0.f;
        float blockTruePeak = 0.f;
        double sumL2 = 0.0;
        double sumR2 = 0.0;
        double sumLR = 0.0;
        float maxGrDb = 0.f;

        const bool doMeters = metersEnabled_.load(std::memory_order_acquire);

        if (bypassDsp) {
            // 即使音效关闭（Bypass），仍对 0 dBFS 满幅原曲施加透明软安全阀，
            // 仅在采样超过 -0.6 dBFS (0.933) 时温和收敛至 -0.2 dBFS (0.977)，
            // 正常未超标信号 100% 零染色直通，防止 44.1kHz->48kHz 系统重采样与满音量外放硬削波破音
            constexpr float kBypassKnee = 0.933254f; // -0.6 dBFS
            constexpr float kBypassCeil = 0.977237f; // -0.2 dBFS
            for (int f = 0; f < frameCount; ++f) {
                float l = softClipSample(interleaved[f * 2], kBypassKnee, kBypassCeil);
                float r = softClipSample(interleaved[f * 2 + 1], kBypassKnee, kBypassCeil);
                interleaved[f * 2] = l;
                interleaved[f * 2 + 1] = r;
                if (doMeters) {
                    const float aL = std::fabs(l);
                    const float aR = std::fabs(r);
                    if (aL > blockPeakL) blockPeakL = aL;
                    if (aR > blockPeakR) blockPeakR = aR;
                    const float midL = std::fabs(0.5f * (prevOut_[0] + l));
                    const float midR = std::fabs(0.5f * (prevOut_[1] + r));
                    blockTruePeak = std::max(blockTruePeak, std::max(std::max(aL, aR), std::max(midL, midR)));
                    prevOut_[0] = l;
                    prevOut_[1] = r;
                    sumL2 += double(l) * l;
                    sumR2 += double(r) * r;
                    sumLR += double(l) * r;
                }
            }
            if (doMeters) {
                publishMeters(blockPeakL, blockPeakR, blockTruePeak, sumL2, sumR2, sumLR, 0.f, frameCount);
            }
            return;
        }

        const float limRelease = std::exp(-1.f / (0.120f * sampleRate_));
        const int limHoldLength = std::max(1, static_cast<int>(0.002f * sampleRate_));
        const bool canRunIr = !irLock_.test_and_set(std::memory_order_acquire);

        for (int f = 0; f < frameCount; ++f) {
            float s[2] = {
                interleaved[f * 2] * preAmpL_,
                interleaved[f * 2 + 1] * preAmpR_
            };

            for (int ch = 0; ch < 2; ++ch) {
                float x = s[ch];
                for (int b = 0; b < kEqBands; ++b) {
                    x = eq_[ch][b].process(x);
                }
                s[ch] = x;
            }

            if (tubeWarmth_ > 0.005f) {
                const float drive = 1.f + tubeWarmth_ * 2.4f;
                const float bias = tubeWarmth_ * 0.14f;
                const float wet = tubeWarmth_ * 0.55f;
                const float invTanhDrive = 1.f / std::tanh(drive);
                for (int ch = 0; ch < 2; ++ch) {
                    const float x = s[ch];
                    const float sat = std::tanh((x + bias) * drive) * invTanhDrive;
                    const float dc = sat - dcX1_[ch] + 0.995f * dcY1_[ch];
                    dcX1_[ch] = sat;
                    dcY1_[ch] = dc;
                    s[ch] = x * (1.f - wet) + dc * wet;
                }
            }

            if (airExciter_ > 0.005f) {
                const float excWet = airExciter_ * 0.28f;
                for (int ch = 0; ch < 2; ++ch) {
                    const float x = s[ch];
                    excLp_[ch] = excLpAlpha_ * excLp_[ch] + (1.f - excLpAlpha_) * x;
                    const float hi = x - excLp_[ch];
                    const float harm = std::tanh(hi * 2.5f) - hi;
                    s[ch] = x + harm * excWet;
                }
            }

            if (canRunIr && irActive_ && irTaps_ > 0) {
                for (int ch = 0; ch < 2; ++ch) {
                    irHistory_[ch][irWritePos_] = s[ch];
                    float acc = 0.f;
                    int idx = irWritePos_;
                    for (int k = 0; k < irTaps_; ++k) {
                        acc += irHistory_[ch][idx] * irKernel_[ch][k];
                        if (--idx < 0) idx = kMaxIrTaps - 1;
                    }
                    s[ch] = s[ch] * (1.f - irWet_) + acc * irWet_;
                }
                irWritePos_ = (irWritePos_ + 1) % kMaxIrTaps;
            }

            if (limiterEnabled_) {
                // 瞬时起音（0ms Attack）+ 采样间真峰值估计（ISP）+ 2ms 保持 + 120ms 平滑释放，
                // 彻底消除旧版 3ms 慢起音导致的鼓点/人声瞬态逃逸硬削波
                const float absPeak = std::max(std::fabs(s[0]), std::fabs(s[1]));
                const float ispL = std::fabs(0.5f * (prevLimIn_[0] + s[0]));
                const float ispR = std::fabs(0.5f * (prevLimIn_[1] + s[1]));
                const float detPeak = std::max(absPeak, std::max(ispL, ispR));
                prevLimIn_[0] = s[0];
                prevLimIn_[1] = s[1];

                if (detPeak >= limEnv_) {
                    limEnv_ = detPeak;
                    limHoldCounter_ = limHoldLength;
                } else if (limHoldCounter_ > 0) {
                    --limHoldCounter_;
                } else {
                    limEnv_ = limRelease * limEnv_ + (1.f - limRelease) * detPeak;
                }

                if (limEnv_ > limiterCeilingLinear_ && limEnv_ > 1e-6f) {
                    const float gain = limiterCeilingLinear_ / limEnv_;
                    s[0] *= gain;
                    s[1] *= gain;
                    const float grDb = 20.f * std::log10(std::max(1e-6f, gain));
                    if (grDb < maxGrDb) maxGrDb = grDb;
                }

                // 限幅器后置软安全阀：锁定真峰值绝不越界
                const float softCeil = std::min(0.96f, limiterCeilingLinear_ * 1.02f);
                const float softKnee = limiterCeilingLinear_ * 0.96f;
                s[0] = softClipSample(s[0], softKnee, softCeil);
                s[1] = softClipSample(s[1], softKnee, softCeil);
            } else {
                // 即使手动关闭限幅器，仍保留末级软饱和安全阀，防止转 16-bit PCM 时平顶硬削波爆音
                s[0] = softClipSample(s[0], 0.90f, 0.985f);
                s[1] = softClipSample(s[1], 0.90f, 0.985f);
            }

            if (doMeters) {
                const float aL = std::fabs(s[0]);
                const float aR = std::fabs(s[1]);
                if (aL > blockPeakL) blockPeakL = aL;
                if (aR > blockPeakR) blockPeakR = aR;

                const float midL = std::fabs(0.5f * (prevOut_[0] + s[0]));
                const float midR = std::fabs(0.5f * (prevOut_[1] + s[1]));
                blockTruePeak = std::max(blockTruePeak, std::max(std::max(aL, aR), std::max(midL, midR)));
                prevOut_[0] = s[0];
                prevOut_[1] = s[1];

                sumL2 += double(s[0]) * s[0];
                sumR2 += double(s[1]) * s[1];
                sumLR += double(s[0]) * s[1];
            }

            interleaved[f * 2] = s[0];
            interleaved[f * 2 + 1] = s[1];
        }

        if (canRunIr) {
            irLock_.clear(std::memory_order_release);
        }

        if (doMeters) {
            publishMeters(blockPeakL, blockPeakR, blockTruePeak, sumL2, sumR2, sumLR, maxGrDb, frameCount);
        }
    }

    DspMeters getMeters() const {
        DspMeters m;
        m.peakLDb = meterPeakLDb_.load(std::memory_order_relaxed);
        m.peakRDb = meterPeakRDb_.load(std::memory_order_relaxed);
        m.truePeakDbtp = meterTruePeakDbtp_.load(std::memory_order_relaxed);
        m.shortTermLufs = meterLufs_.load(std::memory_order_relaxed);
        m.stereoCorrelation = meterCorr_.load(std::memory_order_relaxed);
        m.limiterGrDb = meterGrDb_.load(std::memory_order_relaxed);
        return m;
    }

private:
    static inline float softClipSample(float x, float knee, float ceiling) {
        const float ax = std::fabs(x);
        if (ax <= knee) return x;
        const float headroom = std::max(1e-4f, ceiling - knee);
        const float excess = (ax - knee) / headroom;
        const float shaped = knee + headroom * std::tanh(excess);
        return x >= 0.f ? shaped : -shaped;
    }

    void resetInternal() {
        for (int ch = 0; ch < 2; ++ch) {
            for (auto& bq : eq_[ch]) bq.reset();
            dcX1_[ch] = 0.f;
            dcY1_[ch] = 0.f;
            excLp_[ch] = 0.f;
            prevOut_[ch] = 0.f;
            prevLimIn_[ch] = 0.f;
            std::fill(irHistory_[ch].begin(), irHistory_[ch].end(), 0.f);
        }
        irWritePos_ = 0;
        limEnv_ = 0.f;
        limHoldCounter_ = 0;
    }

    float computeCompositeEqPeakDbLocked() const {
        float peakDb = 0.f;
        const float nyquistGuard = sampleRate_ * 0.47f;
        auto evalAtHz = [&](float hz) {
            if (hz <= 10.f || hz >= nyquistGuard) return;
            const float w = 2.f * kPi * hz / sampleRate_;
            float totalMag = 1.f;
            for (int b = 0; b < kEqBands; ++b) {
                totalMag *= eq_[0][b].magnitudeAt(w);
            }
            if (totalMag > 1.f) {
                const float db = 20.f * std::log10(totalMag);
                if (db > peakDb) peakDb = db;
            }
        };
        for (int i = 0; i < kEqBands; ++i) {
            evalAtHz(kEq20Freqs[i]);
            if (i + 1 < kEqBands) {
                // 评估相邻频段对数中点，精准捕获裙边叠加峰
                evalAtHz(std::sqrt(kEq20Freqs[i] * kEq20Freqs[i + 1]));
            }
        }
        return peakDb;
    }

    void rebuildFiltersLocked() {
        const float bal = activeParams_.channelBalance;
        const float leftBalDb = bal > 0.f ? (-bal * 18.f) : 0.f;
        const float rightBalDb = bal < 0.f ? (bal * 18.f) : 0.f;

        float maxSingleBoost = 0.f;
        for (int i = 0; i < kEqBands; ++i) {
            const float g = activeParams_.gains20[i];
            if (g > maxSingleBoost) maxSingleBoost = g;
            eq_[0][i].setPeaking(sampleRate_, kEq20Freqs[i], g, 1.414f);
            eq_[1][i].setPeaking(sampleRate_, kEq20Freqs[i], g, 1.414f);
        }

        // 基于 20 段串联真实幅频响应计算合成峰值余量，防止相邻频段裙边叠加导致严重过载
        const float compositePeakDb = computeCompositeEqPeakDbLocked();
        const float phaseMarginDb = compositePeakDb > 0.05f
            ? (0.85f + std::min(0.85f, compositePeakDb * 0.06f))
            : 0.f;
        const float harmonicMarginDb =
            activeParams_.tubeWarmth * 0.65f + activeParams_.airExciter * 0.75f;
        const float effectiveBoostDb = std::max(maxSingleBoost, compositePeakDb);
        const float autoHeadroomDb = activeParams_.limiterEnabled
            ? std::clamp(effectiveBoostDb + phaseMarginDb + harmonicMarginDb, 0.f, 20.f)
            : 0.f;

        preAmpL_ = std::pow(10.f, (activeParams_.preAmpDb - autoHeadroomDb + leftBalDb) / 20.f);
        preAmpR_ = std::pow(10.f, (activeParams_.preAmpDb - autoHeadroomDb + rightBalDb) / 20.f);
        tubeWarmth_ = activeParams_.tubeWarmth;
        airExciter_ = activeParams_.airExciter;
        limiterEnabled_ = activeParams_.limiterEnabled;
        limiterCeilingLinear_ = std::pow(10.f, activeParams_.limiterCeilingDb / 20.f);

        const float alpha = 1.f / (1.f + (2.f * kPi * 6000.f / sampleRate_));
        excLpAlpha_ = std::clamp(alpha, 0.05f, 0.95f);
    }

    void publishMeters(
        float blockPeakL,
        float blockPeakR,
        float blockTruePeak,
        double sumL2,
        double sumR2,
        double sumLR,
        float maxGrDb,
        int frameCount
    ) {
        auto toDb = [](float v) -> float {
            return v > 1e-5f ? std::max(-96.f, 20.f * std::log10(v)) : -96.f;
        };
        const double meanPower = 0.5 * (sumL2 + sumR2) / static_cast<double>(frameCount);
        const float lufs = meanPower > 1e-10
            ? static_cast<float>(std::max(-70.0, 10.0 * std::log10(meanPower) - 0.691))
            : -70.f;
        const double denom = std::sqrt(sumL2 * sumR2);
        const float corr = denom > 1e-12
            ? static_cast<float>(std::clamp(sumLR / denom, -1.0, 1.0))
            : 1.f;

        meterPeakLDb_.store(toDb(blockPeakL), std::memory_order_relaxed);
        meterPeakRDb_.store(toDb(blockPeakR), std::memory_order_relaxed);
        meterTruePeakDbtp_.store(toDb(blockTruePeak), std::memory_order_relaxed);
        meterLufs_.store(lufs, std::memory_order_relaxed);
        meterCorr_.store(corr, std::memory_order_relaxed);
        meterGrDb_.store(maxGrDb, std::memory_order_relaxed);
    }

    float sampleRate_ = 48000.f;
    std::atomic<float> pendingSampleRate_{48000.f};
    std::atomic<uint32_t> pendingSampleRateSeq_{0};
    uint32_t appliedSampleRateSeq_ = 0;

    std::atomic<bool> pendingReset_{false};

    std::atomic_flag paramLock_ = ATOMIC_FLAG_INIT;
    DspParamBlock stagingParams_{};
    DspParamBlock activeParams_{};
    std::atomic<uint32_t> pendingParamSeq_{0};
    uint32_t appliedParamSeq_ = 0;

    float preAmpL_ = 1.f;
    float preAmpR_ = 1.f;
    float tubeWarmth_ = 0.f;
    float airExciter_ = 0.f;
    float excLpAlpha_ = 0.5f;
    bool limiterEnabled_ = true;
    float limiterCeilingLinear_ = 0.794328f;
    float limEnv_ = 0.f;
    int limHoldCounter_ = 0;

    std::array<std::array<Biquad, kEqBands>, 2> eq_{};
    float dcX1_[2] = {0.f, 0.f};
    float dcY1_[2] = {0.f, 0.f};
    float excLp_[2] = {0.f, 0.f};
    float prevOut_[2] = {0.f, 0.f};
    float prevLimIn_[2] = {0.f, 0.f};

    std::atomic_flag irLock_ = ATOMIC_FLAG_INIT;
    bool irActive_ = false;
    int irTaps_ = 0;
    float irWet_ = 0.f;
    int irWritePos_ = 0;
    std::array<std::array<float, kMaxIrTaps>, 2> irKernel_{};
    std::array<std::array<float, kMaxIrTaps>, 2> irHistory_{};

    std::atomic<bool> metersEnabled_{false};
    std::atomic<float> meterPeakLDb_{-96.f};
    std::atomic<float> meterPeakRDb_{-96.f};
    std::atomic<float> meterTruePeakDbtp_{-96.f};
    std::atomic<float> meterLufs_{-70.f};
    std::atomic<float> meterCorr_{1.f};
    std::atomic<float> meterGrDb_{0.f};
};

} // namespace xiangyue
