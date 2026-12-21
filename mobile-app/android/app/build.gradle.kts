plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.samar.samar"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.samar.samar"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(24, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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

// Added by tool/setup_platforms.dart: your own key, when android/key.properties exists.
val samarKey = rootProject.file("key.properties")
if (samarKey.exists()) {
    // Read by hand: inside this file the name "java" means the project's java settings, not the package.
    val samarProps = samarKey.readLines()
        .map { it.trim() }
        .filter { it.contains("=") && !it.startsWith("#") }
        .associate { it.substringBefore("=").trim() to it.substringAfter("=").trim() }
    android {
        signingConfigs {
            create("samar") {
                storeFile = rootProject.file(samarProps.getValue("storeFile"))
                storePassword = samarProps.getValue("storePassword")
                keyAlias = samarProps.getValue("keyAlias")
                keyPassword = samarProps.getValue("keyPassword")
            }
        }
        buildTypes.getByName("release").signingConfig = signingConfigs.getByName("samar")
    }
}
