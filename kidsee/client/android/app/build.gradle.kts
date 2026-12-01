import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ---- 签名配置 ----
// 通过环境变量（GitHub Actions）或本地 key.properties 提供正式签名：
//   KEYSTORE_PATH / KEYSTORE_PASSWORD / KEY_ALIAS / KEY_PASSWORD
// 未提供时回退到 debug 签名，保证本地 `flutter run --release` 开箱即用。
fun readSigningConfig(): String? {
    // 1) 环境变量优先（CI 场景）
    val envPath = System.getenv("KEYSTORE_PATH")
    if (envPath != null) {
        return envPath
    }
    // 2) 本地 key.properties（开发者本地正式签名）
    val props = Properties()
    val f = rootProject.file("key.properties")
    if (f.exists()) {
        f.inputStream().use { props.load(it) }
        return props.getProperty("storeFile")
    }
    return null
}

android {
    namespace = "com.kidsee.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // 阶段 C4：flutter_local_notifications 用到 java.time 相关 API
        // Android 低版本需要 core library desugaring 才能运行
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.kidsee.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        // 正式签名：优先读环境变量 / key.properties，缺失则留空
        val storePath = readSigningConfig()
        if (storePath != null) {
            create("release") {
                storeFile = file(storePath)
                storePassword = System.getenv("KEYSTORE_PASSWORD")
                    ?: run {
                        val p = Properties()
                        rootProject.file("key.properties").let { f ->
                            if (f.exists()) {
                                f.inputStream().use { p.load(it) }
                                p.getProperty("storePassword")
                            } else null
                        }
                    }
                keyAlias = System.getenv("KEY_ALIAS")
                    ?: run {
                        val p = Properties()
                        rootProject.file("key.properties").let { f ->
                            if (f.exists()) {
                                f.inputStream().use { p.load(it) }
                                p.getProperty("keyAlias")
                            } else null
                        }
                    }
                keyPassword = System.getenv("KEY_PASSWORD")
                    ?: run {
                        val p = Properties()
                        rootProject.file("key.properties").let { f ->
                            if (f.exists()) {
                                f.inputStream().use { p.load(it) }
                                p.getProperty("keyPassword")
                            } else null
                        }
                    }
            }
        }
    }

    buildTypes {
        release {
            // 有正式签名就用正式签名，否则用 debug 签名兜底
            signingConfig = signingConfigs.findByName("release")
                ?: signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // 配合 isCoreLibraryDesugaringEnabled：把 java.time 相关 API 向下兼容到旧设备
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}
