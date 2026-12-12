import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val firebaseDefines = providers.gradleProperty("dart-defines").orNull.orEmpty()
    .split(",")
    .filter { it.isNotEmpty() }
    .map { Base64.getDecoder().decode(it).toString(Charsets.UTF_8) }
    .associate { it.substringBefore("=") to it.substringAfter("=", "") }

android {
    namespace = "com.printpal.print_pal"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        resValues = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.printpal.print_pal"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        if (firebaseDefines["PRINTPAL_FIREBASE_EMULATOR"] != "true" &&
            !firebaseDefines["FIREBASE_APP_ID"].isNullOrEmpty()) {
            // Android can initialize Firebase before Dart handles a notification tap.
            mapOf(
                "FIREBASE_APP_ID" to "google_app_id",
                "FIREBASE_API_KEY" to "google_api_key",
                "FIREBASE_PROJECT_ID" to "project_id",
                "FIREBASE_MESSAGING_SENDER_ID" to "gcm_defaultSenderId",
                "FIREBASE_STORAGE_BUCKET" to "google_storage_bucket",
            ).forEach { (define, resource) ->
                firebaseDefines[define]?.takeIf { it.isNotBlank() }?.let {
                    resValue("string", resource, it)
                }
            }
        }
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
