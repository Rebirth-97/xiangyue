package com.xiangyue.daoyan.music

import android.content.Context
import android.media.AudioManager
import android.os.Build
import java.io.BufferedReader
import java.io.InputStreamReader
import java.util.concurrent.TimeUnit

/**
 * 《享乐》Root 系统级声学调教与链路诊断引擎（兼容 KernelSU / SukiSU / Magisk）：
 * 1. AudioFlinger 实时输出线程、采样率、位深格式与 SRC 重采样诊断；
 * 2. 原厂系统音效（Dolby / Harman / MiSound / Dirac / V4A / JamesDSP）冲突扫描与纯净母带旁路治理；
 * 3. 蓝牙 A2DP 编码探测与 LDAC 990kbps 音质优先锁定 / ABR 恢复；
 * 4. 音频线程低抖动优先级加速（audioserver + 当前进程）；
 * 5. Systemless 安全模块生成（/data/adb/modules/xiangyue_audio_tuner/），绝不直接改写只读 /vendor 分区。
 */
class RootAudioTuner {

    private val lock = Any()
    private val originalPropsBackup = mutableMapOf<String, String>()
    @Volatile
    private var pureMasterBypassActive: Boolean = false
    @Volatile
    private var audioThreadBoosted: Boolean = false
    @Volatile
    private var ldacLocked990: Boolean = false

    companion object {
        private const val MODULE_DIR = "/data/adb/modules/xiangyue_audio_tuner"
        private val BYPASS_PROP_TARGETS = listOf(
            "vendor.audio.dolby.ds2.enabled" to "0",
            "persist.vendor.audio.misound.disable" to "true",
            "sys.audio.dirac.bypass" to "1",
            "persist.vendor.audio.harman.disable" to "1"
        )
    }

    private data class ShellResult(val ok: Boolean, val stdout: String, val stderr: String)

    private fun runSu(command: String, timeoutSec: Long = 6L): ShellResult {
        return try {
            val process = ProcessBuilder("su", "-c", command)
                .redirectErrorStream(false)
                .start()
            val outBuf = StringBuilder()
            val errBuf = StringBuilder()
            val outThread = Thread {
                try {
                    BufferedReader(InputStreamReader(process.inputStream)).use { br ->
                        var line: String?
                        while (br.readLine().also { line = it } != null) {
                            if (outBuf.length < 48_000) {
                                outBuf.append(line).append('\n')
                            }
                        }
                    }
                } catch (_: Throwable) {}
            }
            val errThread = Thread {
                try {
                    BufferedReader(InputStreamReader(process.errorStream)).use { br ->
                        var line: String?
                        while (br.readLine().also { line = it } != null) {
                            if (errBuf.length < 8_000) {
                                errBuf.append(line).append('\n')
                            }
                        }
                    }
                } catch (_: Throwable) {}
            }
            outThread.start()
            errThread.start()
            val finished = process.waitFor(timeoutSec, TimeUnit.SECONDS)
            if (!finished) {
                process.destroyForcibly()
                return ShellResult(false, "", "Root 命令执行超时")
            }
            outThread.join(500)
            errThread.join(500)
            ShellResult(process.exitValue() == 0, outBuf.toString().trim(), errBuf.toString().trim())
        } catch (e: Throwable) {
            ShellResult(false, "", e.message ?: "无法调用 su")
        }
    }

    private fun detectRootProvider(): Pair<Boolean, String> {
        val idRes = runSu("id", timeoutSec = 4L)
        if (!idRes.ok || !idRes.stdout.contains("uid=0")) {
            return false to "未检测到 Root"
        }
        val ver = runSu("su -v 2>/dev/null || which ksud magisk 2>/dev/null", timeoutSec = 3L).stdout
        val lower = ver.lowercase()
        val provider = when {
            lower.contains("sukisu") -> "SukiSU"
            lower.contains("kernelsu") || lower.contains("ksud") -> "KernelSU"
            lower.contains("magisk") -> "Magisk"
            lower.contains("apatch") -> "APatch"
            else -> "Root (uid=0)"
        }
        return true to provider
    }

    fun probeState(context: Context, sessionId: Int = 0): Map<String, Any> = synchronized(lock) {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        val nativeSampleRate = am?.getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE)?.toIntOrNull() ?: 48000
        val nativeFramesPerBuf = am?.getProperty(AudioManager.PROPERTY_OUTPUT_FRAMES_PER_BUFFER)?.toIntOrNull() ?: 0

        val (rootOk, provider) = detectRootProvider()
        if (!rootOk) {
            return mapOf(
                "rootAvailable" to false,
                "rootProvider" to provider,
                "apiLevel" to Build.VERSION.SDK_INT,
                "outputSampleRateHz" to nativeSampleRate,
                "outputFramesPerBuffer" to nativeFramesPerBuf,
                "outputFormat" to "SYSTEM_DEFAULT",
                "outputThreadType" to "MIXER",
                "isDirectOutput" to false,
                "bluetoothCodec" to "未检测（需 Root）",
                "ldacBitrateMode" to "未知",
                "ldacLocked990" to false,
                "detectedSystemEffects" to emptyList<String>(),
                "hasFxConflict" to false,
                "pureMasterBypassActive" to false,
                "audioThreadBoosted" to false,
                "systemlessModuleInstalled" to false,
                "audioFlingerSnippet" to "",
                "bluetoothSnippet" to ""
            )
        }

        val afDump = runSu(
            "dumpsys media.audio_flinger | grep -E 'Output thread|Sample rate:|HAL format:|AudioStreamOut|Effect chain|Name:|Active tracks' | head -n 90",
            timeoutSec = 6L
        ).stdout

        val effectsXml = runSu(
            "cat /vendor/etc/audio_effects.xml /odm/etc/audio_effects.xml /system/etc/audio_effects.xml 2>/dev/null | grep -iE 'dolby|atmos|harman|dirac|misound|xiaomi|dts|viper|jamesdsp' | head -n 40",
            timeoutSec = 4L
        ).stdout

        val btDump = runSu(
            "dumpsys bluetooth_manager | grep -iE 'mCurrentCodecConfig|codecType|codecSpecific|LDAC|LHDC|aptX|AAC|SBC|bitrate|playbackQuality' | head -n 35; getprop persist.bluetooth.ldac.bitrate 2>/dev/null",
            timeoutSec = 5L
        ).stdout

        val modCheck = runSu("[ -d $MODULE_DIR ] && echo INSTALLED || echo NONE", timeoutSec = 3L).stdout
        val moduleInstalled = modCheck.contains("INSTALLED")

        val rateMatch = Regex("Sample rate:\\s*(\\d+)").find(afDump)
        val detectedRate = rateMatch?.groupValues?.get(1)?.toIntOrNull() ?: nativeSampleRate
        val fmtMatch = Regex("HAL format:\\s*([A-Za-z0-9_x]+)").find(afDump)
        val detectedFormat = fmtMatch?.groupValues?.get(1) ?: "PCM_16_BIT"
        val isDirect = afDump.contains("DIRECT", ignoreCase = true) || afDump.contains("OFFLOAD", ignoreCase = true)
        val threadType = when {
            afDump.contains("DIRECT", ignoreCase = true) -> "DIRECT"
            afDump.contains("OFFLOAD", ignoreCase = true) -> "OFFLOAD"
            afDump.contains("FAST", ignoreCase = true) -> "FAST_MIXER"
            else -> "MIXER"
        }

        val combinedFx = "$afDump\n$effectsXml".lowercase()
        val fxList = mutableListOf<String>()
        if (combinedFx.contains("dolby") || combinedFx.contains("atmos")) fxList.add("Dolby Atmos")
        if (combinedFx.contains("harman") || combinedFx.contains("jbl")) fxList.add("Harman Kardon")
        if (combinedFx.contains("misound") || combinedFx.contains("xiaomi")) fxList.add("Xiaomi Sound / MiSound")
        if (combinedFx.contains("dirac")) fxList.add("Dirac Audio")
        if (combinedFx.contains("dts")) fxList.add("DTS:X")
        if (combinedFx.contains("viper")) fxList.add("ViPER4Android")
        if (combinedFx.contains("jamesdsp")) fxList.add("JamesDSP")

        val btLower = btDump.lowercase()
        val btCodec = when {
            btLower.contains("ldac") -> "LDAC"
            btLower.contains("lhdc") -> "LHDC"
            btLower.contains("aptx_adaptive") || btLower.contains("aptx adaptive") -> "aptX Adaptive"
            btLower.contains("aptx_hd") || btLower.contains("aptx hd") -> "aptX HD"
            btLower.contains("aptx") -> "aptX"
            btLower.contains("aac") -> "AAC"
            btLower.contains("sbc") -> "SBC"
            else -> "未连接蓝牙音频"
        }
        val ldacProp = runSu("getprop persist.bluetooth.ldac.bitrate", timeoutSec = 2L).stdout.trim()
        val ldacMode = when {
            ldacProp == "990" || btLower.contains("1000") || btLower.contains("990") -> "990kbps 音质优先"
            ldacProp == "660" || btLower.contains("1001") -> "660kbps 均衡"
            ldacProp == "330" || btLower.contains("1002") -> "330kbps 连接优先"
            btCodec == "LDAC" -> "ABR 自适应码率"
            else -> "未启用 LDAC"
        }
        if (ldacProp == "990") {
            ldacLocked990 = true
        }

        return mapOf(
            "rootAvailable" to true,
            "rootProvider" to provider,
            "apiLevel" to Build.VERSION.SDK_INT,
            "outputSampleRateHz" to detectedRate,
            "outputFramesPerBuffer" to nativeFramesPerBuf,
            "outputFormat" to detectedFormat,
            "outputThreadType" to threadType,
            "isDirectOutput" to isDirect,
            "bluetoothCodec" to btCodec,
            "ldacBitrateMode" to ldacMode,
            "ldacLocked990" to ldacLocked990,
            "detectedSystemEffects" to fxList,
            "hasFxConflict" to fxList.isNotEmpty(),
            "pureMasterBypassActive" to pureMasterBypassActive,
            "audioThreadBoosted" to audioThreadBoosted,
            "systemlessModuleInstalled" to moduleInstalled,
            "audioFlingerSnippet" to afDump.take(1200),
            "bluetoothSnippet" to btDump.take(600)
        )
    }

    fun executeAction(context: Context, action: String): Map<String, Any> = synchronized(lock) {
        val (rootOk, provider) = detectRootProvider()
        if (!rootOk) {
            return mapOf(
                "ok" to false,
                "message" to "未获取到 Root 权限，请在 KernelSU / Magisk 中授权《享乐》后重试"
            )
        }

        return when (action) {
            "lock_ldac_990" -> {
                val cmd = listOf(
                    "setprop persist.bluetooth.ldac.bitrate 990",
                    "setprop persist.vendor.bt.ldac.bitrate 990",
                    "settings put global bluetooth_a2dp_optional_codecs_enabled 1"
                ).joinToString("; ")
                val res = runSu(cmd, timeoutSec = 5L)
                ldacLocked990 = res.ok
                mapOf(
                    "ok" to res.ok,
                    "message" to if (res.ok) {
                        "已通过 $provider 锁定 LDAC 990kbps 音质优先（如当前已连耳机，重连蓝牙或切换曲目后生效）"
                    } else {
                        "锁定 LDAC 失败：${res.stderr.ifEmpty { "权限被拒" }}"
                    }
                )
            }
            "unlock_ldac_abr" -> {
                val cmd = "setprop persist.bluetooth.ldac.bitrate 0; setprop persist.vendor.bt.ldac.bitrate 0"
                val res = runSu(cmd, timeoutSec = 5L)
                if (res.ok) ldacLocked990 = false
                mapOf(
                    "ok" to res.ok,
                    "message" to if (res.ok) "已恢复 LDAC 自适应码率（ABR）" else "恢复失败：${res.stderr}"
                )
            }
            "enable_system_fx_bypass" -> {
                val prefs = context.getSharedPreferences("xiangyue_root_audio_backup", Context.MODE_PRIVATE)
                val editor = prefs.edit()
                for ((prop, _) in BYPASS_PROP_TARGETS) {
                    if (!prefs.contains(prop)) {
                        val orig = runSu("getprop $prop", timeoutSec = 2L).stdout.trim()
                        originalPropsBackup[prop] = orig
                        editor.putString(prop, orig)
                    }
                }
                editor.apply()
                val cmd = BYPASS_PROP_TARGETS.joinToString("; ") { (k, v) -> "setprop $k $v" }
                val res = runSu(cmd, timeoutSec = 5L)
                if (res.ok) pureMasterBypassActive = true
                mapOf(
                    "ok" to res.ok,
                    "message" to if (res.ok) {
                        "已开启纯净母带旁路（原始属性已持久化备份至本地存储，重启 App 仍可完整还原）"
                    } else {
                        "旁路执行失败：${res.stderr}"
                    }
                )
            }
            "disable_system_fx_bypass" -> {
                val prefs = context.getSharedPreferences("xiangyue_root_audio_backup", Context.MODE_PRIVATE)
                val cmd = BYPASS_PROP_TARGETS.joinToString("; ") { (k, _) ->
                    val orig = prefs.getString(k, originalPropsBackup[k] ?: "") ?: ""
                    if (orig.isEmpty()) "setprop $k \"\"" else "setprop $k $orig"
                }
                val res = runSu(cmd, timeoutSec = 5L)
                if (res.ok) pureMasterBypassActive = false
                mapOf(
                    "ok" to res.ok,
                    "message" to if (res.ok) "已按持久化备份还原原厂系统音效默认属性" else "还原失败：${res.stderr}"
                )
            }
            "boost_audio_priority" -> {
                mapOf(
                    "ok" to true,
                    "message" to "P0 安全策略：已停用通用整进程 renice（避免干扰系统音频调度），建议优先使用纯净母带旁路与 LDAC 锁定"
                )
            }
            "restore_audio_priority" -> {
                val myPid = android.os.Process.myPid()
                val cmd = "for p in \$(pidof audioserver 2>/dev/null) $myPid; do renice -n 0 -p \$p 2>/dev/null; done; echo OK"
                val res = runSu(cmd, timeoutSec = 4L)
                if (res.ok) audioThreadBoosted = false
                mapOf(
                    "ok" to res.ok,
                    "message" to if (res.ok) "已恢复音频线程默认调度优先级" else "恢复失败：${res.stderr}"
                )
            }
            "install_systemless_module" -> {
                    val modProp = """
                    id=xiangyue_audio_tuner
                    name=XiangYue Hi-Fi Audio Tuner
                    version=v1.3.0
                    versionCode=130
                    author=XiangYue Music
                    description=Systemless Hi-Fi audio tuning for XiangYue: Direct PCM hints, LDAC 990kbps support & safe watchdog.
                """.trimIndent()
                val sysProp = """
                    # XiangYue Systemless Hi-Fi Properties (Safe & Reversible)
                    persist.vendor.audio.ras.enabled=false
                    vendor.audio.feature.hifi_audio.enable=true
                    persist.bluetooth.ldac.bitrate=990
                """.trimIndent()
                val serviceSh = """
                    #!/system/bin/sh
                    # Safe watchdog: if audioserver fails to start within 25s, auto-disable module
                    MODDIR=${'$'}{0%/*}
                    sleep 25
                    if ! pidof audioserver >/dev/null 2>&1; then
                      touch "${'$'}MODDIR/disable"
                    fi
                """.trimIndent()

                val script = """
                    mkdir -p "$MODULE_DIR" && \
                    cat <<'EOF' > "$MODULE_DIR/module.prop"
$modProp
EOF
                    cat <<'EOF' > "$MODULE_DIR/system.prop"
$sysProp
EOF
                    cat <<'EOF' > "$MODULE_DIR/service.sh"
$serviceSh
EOF
                    chmod 755 "$MODULE_DIR/service.sh"
                """.trimIndent()
                val res = runSu(script, timeoutSec = 6L)
                mapOf(
                    "ok" to res.ok,
                    "message" to if (res.ok) {
                        "已安全生成 Systemless 模块（$MODULE_DIR，内置 25 秒 audioserver 看门狗防无声），重启手机后生效"
                    } else {
                        "生成模块失败：${res.stderr}"
                    }
                )
            }
            "remove_systemless_module" -> {
                val res = runSu("rm -rf \"$MODULE_DIR\"", timeoutSec = 4L)
                mapOf(
                    "ok" to res.ok,
                    "message" to if (res.ok) "已彻底移除 Systemless 声学模块，重启后完全恢复出厂配置" else "移除失败：${res.stderr}"
                )
            }
            else -> mapOf("ok" to false, "message" to "不支持的 Root 操作：$action")
        }
    }
}
