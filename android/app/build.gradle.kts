import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

val signingReady = keystorePropertiesFile.exists() &&
    keystoreProperties["storeFile"] != null &&
    rootProject.file(keystoreProperties["storeFile"] as String).exists()

// An `assemble` request also builds release variants, so treat it as one.
val releaseRequested = gradle.startParameter.taskNames.any {
    it.contains("Release", ignoreCase = true) || it.equals("assemble", ignoreCase = true)
}

android {
    namespace = "com.kontaa.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.kontaa.app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (signingReady) {
                storeFile = rootProject.file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // Debug builds and local profiles still need a signing config, so
            // the fallback stays; the check below refuses a release assembly.
            signingConfig = if (signingReady) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

if (releaseRequested && !signingReady) {
    error(
        "android/key.properties (or the keystore it points at) is missing. A " +
            "release build signed with the debug key cannot be updated by anyone " +
            "but this machine, so it is refused. Copy android/key.properties.example " +
            "to android/key.properties and point storeFile at the upload keystore.",
    )
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
