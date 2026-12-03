# R8 rules for the release build (the Google Play bundle). The Flutter Gradle
# plugin gives the release build proguard-android-optimize.txt, its own
# flutter_proguard_rules.pro (which keeps every FlutterPlugin class) and this
# file; each library adds its own consumer rules. The keeps below go further
# than those and keep whole packages. ci.yml's android-release-check job
# compiles a release build on every pull request, and prints R8's
# missing_rules.txt when R8 stops.

# Flutter engine: keep entry points and JNI hooks.
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keepattributes *Annotation*

# Google Play Core, for Flutter's deferred components, which Veil does not
# use. The keep above holds every class in io.flutter.embedding, among them
# FlutterPlayStoreSplitApplication (extends
# com.google.android.play.core.splitcompat.SplitCompatApplication) and
# PlayStoreDeferredComponentManager (uses
# com.google.android.play.core.splitinstall.*). The engine compiles against
# Play Core but leaves it out of the flutter_embedding POM (files.json lists
# com.google.android.play:core with no "provides", and generate_pom_file.py
# skips such entries), so the classes are not in the app, and R8 stops a
# release build on "Missing class com.google.android.play.core..." without
# this. Nothing in Veil reaches those two classes; adding Play Core instead
# would ship an unused library.
-dontwarn com.google.android.play.core.**

# flutter_secure_storage 9 and the libraries it uses for its cipher
# (androidx.security.crypto, Tink). Kept whole so R8 strips no lookup by name.
# Tink's annotations (error_prone_annotations, jsr305) come in through
# tink-android's own POM, so they need no -dontwarn here.
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class androidx.security.crypto.** { *; }
-keep class com.google.crypto.tink.** { *; }

# libsignal: the Rust core calls back into these classes by name over JNI.
-keep class org.signal.libsignal.** { *; }
-keepclassmembers class org.signal.libsignal.** { *; }
-keep class io.veil.mobile.crypto.** { *; }

# Kotlin coroutines — prevent obfuscation breaking lambda metadata.
-keepclassmembernames class kotlinx.** { volatile <fields>; }

# Optional TLS providers that some HTTP libraries look up by name. No plugin
# in pubspec.lock brings OkHttp today (the http package uses Dart's own
# client); these only silence warnings and keep nothing.
-dontwarn org.bouncycastle.**
-dontwarn org.conscrypt.**
-dontwarn org.openjsse.**

# Strip android.util.Log debug/verbose calls from release builds. Errors
# and warnings still flow through.
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
}

# Keep platform-channel method signatures used by AndroidManifest providers.
-keep class io.veil.mobile.** { *; }
