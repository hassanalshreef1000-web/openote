plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.openote"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.openote"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // **64-bit ARM only.** `--target-platform android-arm64` decides how the
        // Dart is compiled; it does not touch the PREBUILT libraries the
        // plugins bring, so a "arm64" APK was still 40 MB of x86_64 and
        // armeabi-v7a copies of pdfium, sqlite and mpv that no phone in this
        // household would ever load. Every Android phone in use is arm64.
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
    }

    packaging {
        jniLibs {
            // **No libmpv.** Video is greyed out on Android because media_kit's
            // engine is desktop libraries (`platformCanLoadEngine` is false
            // there), so nothing ever opens this file: it was 12 MB of the
            // APK. If video is ever turned on for Android, this line goes.
            //
            // **And no other ABIs.** `ndk.abiFilters` above filters the
            // libraries the build itself produces; the plugins ship their
            // libraries inside AARs, and those arrived in the package anyway
            // (8 MB of x86_64 and 5.6 MB of armeabi-v7a in a build that had
            // already asked for arm64 only). Excluding them here is what
            // actually takes them out of the APK.
            excludes += setOf(
                "**/libmpv.so",
                "lib/x86_64/**",
                "lib/armeabi-v7a/**",
            )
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

dependencies {
    // The pen-input transform is pure arithmetic with no Android types, so its
    // tests run on the JVM: `./gradlew testDebugUnitTest` in app/android, and the
    // Android workflow runs it before it builds the APK.
    testImplementation("junit:junit:4.13.2")
}
