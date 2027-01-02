import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing is supplied out of tree. android/key.properties is
// gitignored, as is the keystore it points at: losing that keystore means
// losing the ability to ship updates under this listing.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        load(FileInputStream(keystorePropertiesFile))
    }
}
val hasReleaseKeystore = keystorePropertiesFile.exists()

val runtimeLibraries: List<String> by rootProject.extra

android {
    namespace = "com.kapybara.kapynotes"
    // Pinned above `flutter.compileSdkVersion`, which is still 36 in this
    // Flutter version. flutter_secure_storage 11 publishes AAR metadata
    // demanding 37, and the release bundle simply will not link without it:
    // `checkReleaseAarMetadata` fails the build rather than warning.
    //
    // Compiling against a newer SDK does not change how the app behaves on a
    // device — that is `targetSdk`, left on Flutter's default below. AGP 9.1.1
    // names 36 as its highest *recommended* compileSdk and warns about 37; the
    // warning is the price of the dependency, and the alternative is holding
    // secure storage back on the one plugin that holds the account key.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // java.time on Android 7, which flutter_local_notifications schedules
        // reminders with.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.kapybara.kapynotes"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Stated rather than inherited: current Flutter camera and photo
        // picker implementations support Android 7.0 and newer. A Flutter
        // upgrade that lowered its default would otherwise compile an app
        // whose capture surface fails at runtime on old devices.
        minSdk = maxOf(24, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Runs the widget renders in src/androidTest, through
        // tool/ci/android_widget_renders.sh.
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    signingConfigs {
        create("release") {
            if (hasReleaseKeystore) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // Stated rather than inherited. Flutter's Gradle plugin turns R8
            // on for a release build by itself, and R8 is what keeps the dex
            // under four megabytes with CameraX, Media3 and Play Core in it —
            // but a default is a thing a plugin upgrade can change without a
            // word, and the build would go on succeeding at twice the size.
            // The plugin still adds its own keep rules alongside these.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles("proguard-rules.pro")
            // Function names for a native crash in the Play console, without
            // the full debug info of every speech library: FULL puts 220 MB
            // of symbols in the bundle for a 14 MB download and slows every
            // upload. Play strips both before delivery either way.
            ndk {
                debugSymbolLevel = "SYMBOL_TABLE"
            }
            // Falls back to the debug key so `flutter run --release` still
            // works without the keystore. That build is not uploadable, and
            // preflight_android.sh fails rather than let one reach Play.
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }

    // See android/speech_runtime/build.gradle.kts and
    // android/translation_runtime/build.gradle.kts.
    dynamicFeatures += setOf(":speech_runtime", ":translation_runtime")
}

// The speech engines' native code leaves the base here and is packaged by
// `:speech_runtime` for Play to deliver on demand. Release only: a debug APK
// has no Play behind it, and keeping the libraries in it is what lets
// `flutter run` and the emulator integration tests exercise the engines at
// all. Done through the variant API because a `packaging {}` block written
// inside `buildTypes.release` resolves to the android-wide one and excludes
// them from debug too — measured: the debug APK lost libsherpa-onnx-c-api.so.
androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.addAll(runtimeLibraries.map { "**/$it" })
    }
}

dependencies {
    // The java.time that desugaring above supplies below Android 8.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")

    // Asking Play for the speech runtime module, and making it loadable in
    // the same process once it has arrived (SplitCompat).
    implementation("com.google.android.play:feature-delivery-ktx:2.1.0")

    // Asking Play whether it has a newer version for this install, for
    // Settings › About & updates. Only the question: updating happens in the
    // Play Store, which the page links to.
    implementation("com.google.android.play:app-update:2.1.0")

    // Play's own rating card, asked for after a good moment: see
    // StoreRating. The card is Play's, shown as it is.
    implementation("com.google.android.play:review:2.0.2")

    // Gemini Nano through AICore, for automatic note titles. Its minSdk is 26
    // against the app's 24: see the overrideLibrary in AndroidManifest.xml.
    implementation("com.google.mlkit:genai-prompt:1.0.0-beta5")

    // Lets ML Kit find the components of the on-demand translation_runtime
    // module once Play has added it, without a restart: Google's documented
    // requirement for ML Kit in a dynamic feature. A 4 KB registrar, with no
    // translation code or models of its own. It still names the monolithic
    // Play Core 1.10, whose classes clash with feature-delivery's above; the
    // one call it makes, InternalFrameworkListenerExtensions'
    // registerFrameworkListener, is in feature-delivery 2.1.0 unchanged.
    implementation("com.google.mlkit:playstore-dynamic-feature-support:16.0.0-beta2") {
        exclude(group = "com.google.android.play", module = "core")
    }

    // The smaller copy of a long video (VideoShrink.kt). Pinned to the Media3
    // that video_player_android already brings, so the app carries one.
    implementation("androidx.media3:media3-transformer:1.9.2")
    implementation("androidx.media3:media3-effect:1.9.2")

    // Sign in with Google: Credential Manager's sheet, the Play services
    // provider behind it on Android 13 and older, and Google's ID token
    // option for it (GoogleSignIn in SignIn.kt).
    implementation("androidx.credentials:credentials:1.6.0")
    implementation("androidx.credentials:credentials-play-services-auth:1.6.0")
    implementation("com.google.android.libraries.identity.googleid:googleid:1.2.1")

    // The version integration_test already puts in every debug build, so
    // the widget renders run against the same runner the app carries.
    androidTestImplementation("androidx.test:runner:1.2.0")

    // Tombstone parsing has no Android types to mock. The emulator proof
    // still sends a real native crash.
    testImplementation("junit:junit:4.13.2")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
