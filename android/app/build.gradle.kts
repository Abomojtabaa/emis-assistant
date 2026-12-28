plugins {
    id("com.android.application")
    // Kotlin is explicitly enabled because android.builtInKotlin=false in gradle.properties.
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    buildFeatures {
        // The secure product flavor defines its app name using resValue().
        resValues = true
    }

    namespace = "iq.moedu.emis.emis_app"
    compileSdk = 36
    // Keep the Android NDK version explicit and stable for native Flutter plugins.
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "iq.moedu.emis.emis_app"
        minSdk = 23

        // Google Play target API requirement: Android 16 / API 36.
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    flavorDimensions += "edition"
    productFlavors {
        create("original") {
            dimension = "edition"
        }
        create("secure") {
            dimension = "edition"
            // Explicitly pin the Play Store package ID for this release flavor.
            // The release signing certificate must also match the installed app.
            applicationId = "iq.moedu.emis.emis_app"
            resValue("string", "app_name", "مساعد EMIS")
        }
    }

    signingConfigs {
        create("release") {
            val keystorePath = System.getenv("ANDROID_KEYSTORE_PATH")
            val storePasswordValue = System.getenv("ANDROID_KEYSTORE_PASSWORD")
            val keyPasswordValue = System.getenv("ANDROID_KEY_PASSWORD")

            if (!keystorePath.isNullOrBlank()) {
                storeFile = file(keystorePath)
            }

            storePassword = storePasswordValue ?: ""
            keyPassword = keyPasswordValue ?: ""
            keyAlias = "emis-release"
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")

            // Preserve the project's existing R8 setting.
            isMinifyEnabled = true

            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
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

// Read-only ICAO NFC experiment (Android only).
dependencies {
    // Browser-backed notebook login with a return path to the app.
    implementation("androidx.browser:browser:1.8.0")
    // Bundled Latin OCR: works locally, without downloading a recognition model.
    implementation("com.google.mlkit:text-recognition:16.0.1")
    // Private live MRZ camera; Android-only, no new Flutter platform plugin.
    implementation("androidx.activity:activity:1.9.3")
    implementation("androidx.camera:camera-camera2:1.4.2")
    implementation("androidx.camera:camera-lifecycle:1.4.2")
    implementation("androidx.camera:camera-view:1.4.2")
    implementation("org.jmrtd:jmrtd:0.7.31")
    implementation("net.sf.scuba:scuba-sc-android:0.0.23")
    implementation("org.bouncycastle:bcprov-jdk15on:1.69")
}
