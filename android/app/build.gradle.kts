import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.xiangyue.daoyan.music"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "30.0.16248370"
    if (file("D:/Dev/android-ndk-r30").exists()) {
        ndkPath = "D:/Dev/android-ndk-r30"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.xiangyue.daoyan.music"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
            excludes += setOf("lib/x86/**", "lib/x86_64/**")
        }
    }

    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.media3:media3-exoplayer:1.4.1")
}

// 将纯自实现 WatchMan/NEDevice 预编译 DEX 直接并入主 APK classesN.dex（不经过 R8 改写，保证 JNI 类加载器一致）
tasks.matching { it.name == "minifyReleaseWithR8" }.configureEach {
    val srcWatchDex = File(project.projectDir, "libs/mobsec_classes.dex")
    val stateFile = File(project.layout.buildDirectory.get().asFile, "tmp/xy_watchman_dex_index.txt")
    doLast {
        val dexDir = File(project.layout.buildDirectory.get().asFile, "intermediates/dex/release/minifyReleaseWithR8")
        dexDir.mkdirs()
        stateFile.parentFile?.mkdirs()
        if (stateFile.exists()) {
            val oldName = stateFile.readText().trim()
            if (oldName.isNotEmpty()) File(dexDir, oldName).delete()
            stateFile.delete()
        }
        // 清理目录中任何非标准 classes*.dex 的杂项文件，防止被当成 DEX 打包
        dexDir.listFiles()?.forEach { f ->
            if (f.isFile && !(f.name == "classes.dex" || Regex("""classes\d+\.dex""").matches(f.name))) {
                f.delete()
            }
        }
        var maxNum = 1
        dexDir.listFiles()?.forEach { f ->
            val m = Regex("""classes(\d+)\.dex""").matchEntire(f.name)
            if (m != null) maxNum = maxOf(maxNum, m.groupValues[1].toInt())
            else if (f.name == "classes.dex") maxNum = maxOf(maxNum, 1)
        }
        val outName = if (maxNum == 1 && !File(dexDir, "classes.dex").exists()) "classes.dex" else "classes${maxNum + 1}.dex"
        srcWatchDex.copyTo(File(dexDir, outName), overwrite = true)
        stateFile.writeText(outName)
        println("Injected WatchMan prebuilt DEX as $outName")
    }
}

// 预编译 DEX 直接并入 classesN.dex 时禁用可选的基线 ArtProfile 编译任务（不影响功能）
tasks.matching { it.name == "compileReleaseArtProfile" }.configureEach {
    enabled = false
}
