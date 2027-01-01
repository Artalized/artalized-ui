plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The release signing key, read by scripts/release.sh from the owner's local secrets
// (~/.artalized-secrets, never this repository; scripts/release-ui.py
// --require-release-credentials refuses a release build without it).
// Without it a local `flutter run --release` falls back to the debug key, which is never published.
val releaseKeystorePath: String? = System.getenv("ARTALIZED_ANDROID_KEYSTORE_PATH")

android {
    namespace = "com.artalized.artalized_ui"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.artalized.artalized_ui"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseKeystorePath != null) {
            create("release") {
                storeFile = file(releaseKeystorePath)
                storePassword = System.getenv("ARTALIZED_ANDROID_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("ARTALIZED_ANDROID_KEY_ALIAS")
                keyPassword = System.getenv("ARTALIZED_ANDROID_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (releaseKeystorePath != null) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // FileProvider, for UpdateFileProvider.kt.
    implementation("androidx.core:core:1.13.1")
}
