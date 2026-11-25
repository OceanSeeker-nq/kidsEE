pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "8.11.1" apply false
    id("org.jetbrains.kotlin.android") version "2.2.20" apply false
}

// 插件模块（file_picker / audio_service 等）需要用同一套仓库
// 才能解析 io.flutter:flutter_embedding_debug。
//
// 注意：Flutter 引擎产物的地址必须跟真实可用的镜像一致。实测：
//   flutter-io.cn/download.flutter.io         → 404（不是完整 maven 镜像）
//   storage.flutter-io.cn/download.flutter.io → OK
//   storage.googleapis.com                     → 国内直连卡死到超时
// 环境变量 FLUTTER_STORAGE_BASE_URL 当前指向 flutter-io.cn，不能直接用，
// 所以这里写死 storage.flutter-io.cn 作为主源。
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.PREFER_SETTINGS)
    repositories {
        google()
        mavenCentral()
        maven(url = "https://storage.flutter-io.cn/download.flutter.io")
        // 备选：能直接访问 Google 的环境可取消注释
        // maven(url = "https://storage.googleapis.com/download.flutter.io")
    }
}

include(":app")
