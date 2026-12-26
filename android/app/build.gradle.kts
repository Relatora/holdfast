import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// `flutter build apk --debug -P carEmulator=true` makes a build for the Android
// Automotive OS emulator, to try the car screens without a phone or a car. It
// is for testing only: one build can't serve both a phone connected to a car
// and a car that runs Android itself.
val carEmulator = providers.gradleProperty("carEmulator").isPresent

// The server this app is built for: lib/config.dart has the same default. The
// world widget asks it for news while the app itself isn't running, so it has
// to know it too. Flutter hands its --dart-define values on in base64.
val holdfastServer = providers.gradleProperty("dart-defines").orNull.orEmpty().split(",").filter { it.isNotEmpty() }
    .map { String(Base64.getDecoder().decode(it)) }
    .firstOrNull { it.startsWith("HOLDFAST_SERVER=") }?.substringAfter("=")
    ?: "http://localhost:8787"

// Android refuses connections without encryption. A server on somebody's own
// network has none, so that one address is let through, and nothing else is.
val networkRules = layout.buildDirectory.dir("generated/networkRules").get().asFile
networkRules.resolve("xml/network_rules.xml").apply {
    val host = uri(holdfastServer)
    parentFile.mkdirs()
    val rule = if (host.scheme != "http") "" else
        """<domain-config cleartextTrafficPermitted="true"><domain includeSubdomains="false">${host.host}</domain></domain-config>"""
    writeText(
        """<?xml version="1.0" encoding="utf-8"?>
<network-security-config><base-config cleartextTrafficPermitted="false"/>$rule</network-security-config>
""",
    )
}

android {
    namespace = "dev.holdfast.holdfast"
    // flutter_local_notifications and androidx.core 1.19 compile against
    // API 37. Only the APIs the build can see change; targetSdk (runtime
    // behaviour) and minSdk (supported devices) stay Flutter's defaults.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications uses java.time, which older Android
        // versions only have through desugaring.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.holdfast.holdfast"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Android runs cars itself from version 10 (API 29) on.
        minSdk = if (carEmulator) 29 else flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildFeatures.resValues = true
    defaultConfig.resValue("string", "holdfast_server", holdfastServer)
    sourceSets.getByName("main").res.srcDir(networkRules)

    if (carEmulator) {
        sourceSets.getByName("debug").manifest.srcFile("src/carEmulator/AndroidManifest.xml")
    }

    testOptions {
        // The car screens are tested on this machine, without a phone.
        unitTests.isIncludeAndroidResources = true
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")

    // Android Auto: `app` is the templates, `app-projected` what connects a
    // phone to a car. The in-car emulator has its own way in instead.
    implementation("androidx.car.app:app:1.8.0")
    // Whole names, because the release build's lint check reads this file as text.
    if (carEmulator) {
        implementation("androidx.car.app:app-automotive:1.8.0")
    } else {
        implementation("androidx.car.app:app-projected:1.8.0")
    }
    testImplementation("androidx.car.app:app-testing:1.8.0")
    testImplementation("org.robolectric:robolectric:4.16.1")
    testImplementation("junit:junit:4.13.2")
}
