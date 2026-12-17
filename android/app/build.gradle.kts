import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val dartDefineValues: Map<String, String> =
    if (project.hasProperty("dart-defines")) {
        project.property("dart-defines").toString()
            .split(",")
            .mapNotNull { encoded ->
                runCatching {
                    String(Base64.getDecoder().decode(encoded))
                }.getOrNull()
            }
            .mapNotNull { entry ->
                val idx = entry.indexOf('=')
                if (idx > 0) entry.substring(0, idx) to entry.substring(idx + 1) else null
            }
            .toMap()
    } else {
        emptyMap()
    }

val mapsSecrets = Properties().apply {
    val secretsFile = rootProject.file("secrets.properties")
    val localPropsFile = rootProject.file("local.properties")
    if (secretsFile.exists()) {
        secretsFile.inputStream().use { load(it) }
    } else if (localPropsFile.exists()) {
        localPropsFile.inputStream().use { load(it) }
    }
}
val resolvedMapsKey: String = (
    dartDefineValues["GOOGLE_MAPS_API_KEY"]?.takeIf { it.isNotBlank() }
        ?: mapsSecrets.getProperty("GOOGLE_MAPS_API_KEY", "").takeIf { it.isNotBlank() }
        ?: mapsSecrets.getProperty("MAPS_API_KEY", "")
    )

android {
    namespace = "com.example.village_connect"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.village_connect"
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
        manifestPlaceholders["MAPS_API_KEY"] = resolvedMapsKey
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
