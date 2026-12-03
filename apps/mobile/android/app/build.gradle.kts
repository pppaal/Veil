import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The libsignal bridge (app/src/libsignal) and Signal's prebuilt native
// libraries are compiled in only when asked for:
//   flutter build apk --dart-define=VEIL_CRYPTO_ADAPTER=libsignal --android-project-arg=veil.libsignal=true
// Default builds leave both out; the Dart side then finds no bridge and the
// libsignal adapter, if selected, reports it unavailable. The bridge has not
// been built into an app on a real toolchain yet.
val veilLibsignal = providers.gradleProperty("veil.libsignal").orNull == "true"

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("keystore.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use(keystoreProperties::load)
}

android {
    namespace = "io.veil.mobile"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications uses java.time on every API level and
        // fails the AAR metadata check without library desugaring.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    sourceSets {
        getByName("main") {
            java.srcDir(if (veilLibsignal) "src/libsignal/kotlin" else "src/nolibsignal/kotlin")
        }
    }

    defaultConfig {
        applicationId = "io.veil.mobile"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // No silent debug-key fallback for release builds. Silently
            // signing release artifacts with the debug key has shipped
            // unverifiable APKs in the past; fail loudly so the operator
            // knows to provision keystore.properties.
            if (gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }
                && !keystorePropertiesFile.exists()
            ) {
                throw GradleException(
                    "Release build requires android/keystore.properties. " +
                        "Refusing to fall back to the debug keystore. " +
                        "See apps/mobile/README.md for keystore provisioning."
                )
            }
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
        // The Flutter Gradle plugin adds `profile` as a copy of `debug`: the
        // debug key, and debuggable. CI builds the testers' APK in profile
        // mode and, when the owner's beta key is in the Actions secrets,
        // writes keystore.properties from it (scripts/ci/android-signing.sh,
        // which ci.yml runs, and play-bundle.yml for the release bundle;
        // docs/android-beta-today.md). Then every profile APK is signed with
        // that one key, so a newer APK installs over the old app and keeps its
        // account, and it is not debuggable, so `adb run-as` cannot read the
        // app's storage. Without the file nothing changes.
        getByName("profile") {
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
                isDebuggable = false
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Version from flutter_local_notifications' README; bump with that plugin.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // FileProvider, which VeilOpenFileProvider extends to hand one decrypted
    // file to the app it is opened with: the version image_picker_android
    // already brings in.
    implementation("androidx.core:core:1.18.0")
    if (veilLibsignal) {
        // Signal's audited protocol implementation (Rust core + JNI, prebuilt
        // AAR from Maven Central). Pinned exactly; bump together with the iOS
        // LibSignalClient package and docs/reproducible-builds.md.
        implementation("org.signal:libsignal-android:0.86.5")
    }
}
