import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Build one ABI at a time, matching the droidpy AAR:
//   flutter build apk --release --target-platform android-arm64
//   flutter build apk --release --target-platform android-x64
val flutterTargetPlatform = providers.gradleProperty("target-platform").orNull ?: "android-arm64"
val androidAbi = when (flutterTargetPlatform) {
    "android-arm64" -> "arm64-v8a"
    "android-x64" -> "x86_64"
    else -> throw GradleException(
        "Unsupported target platform '$flutterTargetPlatform'. " +
            "Build with --target-platform android-arm64 or android-x64.",
    )
}

// Release signing: set DROIDPY_RELEASE_KEYSTORE, DROIDPY_RELEASE_KEYSTORE_PASSWORD,
// DROIDPY_RELEASE_KEY_ALIAS and DROIDPY_RELEASE_KEY_PASSWORD (environment variables,
// -P Gradle properties or root keystore.properties) to sign release builds with
// a real key. Otherwise release builds use the debug key for demo builds.
val signingProperties = Properties().apply {
    val propertiesFile = rootProject.file("keystore.properties")
    if (propertiesFile.isFile) {
        propertiesFile.inputStream().use { load(it) }
    }
}
fun signingValue(name: String): String? =
    providers.gradleProperty(name).orNull
        ?: signingProperties.getProperty(name)
        ?: System.getenv(name)
val releaseKeyStore = signingValue("DROIDPY_RELEASE_KEYSTORE")
val releaseKeyStorePassword = signingValue("DROIDPY_RELEASE_KEYSTORE_PASSWORD")
val releaseKeyAlias = signingValue("DROIDPY_RELEASE_KEY_ALIAS")
val releaseKeyPassword = signingValue("DROIDPY_RELEASE_KEY_PASSWORD")
val releaseSigningRequested = listOf(
    releaseKeyStore,
    releaseKeyStorePassword,
    releaseKeyAlias,
    releaseKeyPassword,
).any { !it.isNullOrBlank() }
if (releaseSigningRequested) {
    val missing = listOf(
        "DROIDPY_RELEASE_KEYSTORE" to releaseKeyStore,
        "DROIDPY_RELEASE_KEYSTORE_PASSWORD" to releaseKeyStorePassword,
        "DROIDPY_RELEASE_KEY_ALIAS" to releaseKeyAlias,
        "DROIDPY_RELEASE_KEY_PASSWORD" to releaseKeyPassword,
    ).filter { it.second.isNullOrBlank() }.map { it.first }
    if (missing.isNotEmpty()) {
        throw GradleException(
            "Incomplete release signing configuration; missing: " + missing.joinToString(", "),
        )
    }
    val keystoreFile = rootProject.file(releaseKeyStore!!)
    if (!keystoreFile.isFile) {
        throw GradleException("Release keystore not found: $keystoreFile")
    }
}

android {
    namespace = "dev.intersetwq.pockettube"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.intersetwq.pockettube"
        // The droidpy AAR targets API 24+.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk {
            abiFilters += androidAbi
        }
    }

    packaging {
        jniLibs {
            // The droidpy loader imports Python extension modules from nativeLibraryDir.
            useLegacyPackaging = true
            excludes += listOf("armeabi-v7a", "arm64-v8a", "x86", "x86_64")
                .filter { it != androidAbi }
                .map { "lib/$it/**" }
        }
    }

    signingConfigs {
        if (releaseSigningRequested) {
            create("release") {
                storeFile = rootProject.file(releaseKeyStore!!)
                storePassword = releaseKeyStorePassword!!
                keyAlias = releaseKeyAlias!!
                keyPassword = releaseKeyPassword!!
            }
        }
    }

    buildTypes {
        release {
            // Real release keys come from DROIDPY_RELEASE_* (see docs/release.md);
            // demo builds fall back to the debug key so `flutter build apk --release` works as-is.
            signingConfig = if (releaseSigningRequested) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

dependencies {
    implementation(files("libs/ytdlp_core-0.1.0-android.aar"))
    implementation("androidx.media3:media3-exoplayer:1.9.1")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
