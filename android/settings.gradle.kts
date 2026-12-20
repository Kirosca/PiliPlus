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

    // 默认：非 CI 环境使用阿里云镜像；CI（GitHub Actions 会设置 CI=true）自动走官方仓库。
    // 可在 android/local.properties 中用 aliyun.mirror=true/false 强制覆盖。
    val useAliyunMirror =
        run {
            val props = java.util.Properties()
            val propsFile = file("local.properties")
            if (propsFile.exists()) {
                propsFile.inputStream().use { props.load(it) }
            }
            props.getProperty("aliyun.mirror")?.toBoolean()
                ?: (System.getenv("CI") != "true")
        }

    repositories {
        if (useAliyunMirror) {
            maven(url = "https://maven.aliyun.com/repository/google")
            maven(url = "https://maven.aliyun.com/repository/central")
            maven(url = "https://maven.aliyun.com/repository/gradle-plugin")
            maven(url = "https://maven.aliyun.com/repository/public")
        }
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
}

include(":app")
