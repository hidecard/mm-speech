plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing is opt-in via environment variables so no secret ever
// lives in the repo (full setup: docs/SIGNING.md). When all four vars
// are set, the release build is signed with that keystore; when none
// are set it falls back to the debug key so local/CI test builds keep
// working. A partial set fails the build instead of silently shipping
// a debug-signed "release".
val releaseKeystorePath = System.getenv("MM_SPEECH_KEYSTORE_PATH")
val releaseKeystorePassword = System.getenv("MM_SPEECH_KEYSTORE_PASSWORD")
val releaseKeyAlias = System.getenv("MM_SPEECH_KEY_ALIAS")
val releaseKeyPassword = System.getenv("MM_SPEECH_KEY_PASSWORD")
val releaseSigningEnv = listOf(
    releaseKeystorePath,
    releaseKeystorePassword,
    releaseKeyAlias,
    releaseKeyPassword,
)
val hasReleaseSigning = releaseSigningEnv.all { !it.isNullOrBlank() }
if (!hasReleaseSigning && releaseSigningEnv.any { !it.isNullOrBlank() }) {
    throw GradleException(
        "Partial release signing config: set all of MM_SPEECH_KEYSTORE_PATH, " +
            "MM_SPEECH_KEYSTORE_PASSWORD, MM_SPEECH_KEY_ALIAS and " +
            "MM_SPEECH_KEY_PASSWORD, or none of them (debug-signed build). " +
            "See docs/SIGNING.md."
    )
}

android {
    namespace = "com.hidecard.mm_speech"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.hidecard.mm_speech"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        // Pin the debug config to ~/.android/debug.keystore
        // explicitly. AGP's implicit debug keystore location depends
        // on ANDROID_SDK_HOME / ANDROID_USER_HOME / daemon home, so
        // in CI it did NOT reliably use the Actions-cached keystore
        // the workflow restores to ~/.android/debug.keystore — each
        // release could mint a fresh debug key and Android then
        // refused to update ("Conflicting app signatures").
        // Conditional on existence: a fresh dev machine without the
        // file keeps AGP's auto-generated debug key behaviour.
        getByName("debug") {
            val debugKeystore =
                file("${System.getProperty("user.home")}/.android/debug.keystore")
            if (debugKeystore.exists()) {
                storeFile = debugKeystore
                storePassword = "android"
                keyAlias = "androiddebugkey"
                keyPassword = "android"
                logger.lifecycle(
                    "Mm Speech: debug signing uses $debugKeystore"
                )
            }
        }
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(releaseKeystorePath!!)
                storePassword = releaseKeystorePassword
                storeType = "PKCS12"
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // Release-signed only when the MM_SPEECH_* env vars above
            // are all present; otherwise debug-signed (test builds).
            // Note: Android refuses to update a debug-signed install
            // with a release-signed APK — first signed release needs
            // uninstall/reinstall. See docs/SIGNING.md.
            signingConfig = if (hasReleaseSigning) {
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
