import java.io.File
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

val releaseSigningProperties = Properties()
val releaseSigningPropertiesFile = File(project.rootDir, "release-signing.properties.local")
if (releaseSigningPropertiesFile.exists()) {
    releaseSigningPropertiesFile.inputStream().use { releaseSigningProperties.load(it) }
}

fun releaseProperty(name: String): String? =
    (findProperty(name) as String? ?: System.getenv(name) ?: releaseSigningProperties.getProperty(name))
        ?.trim()
        ?.removePrefix("\uFEFF")
        ?.trim()
        ?.takeIf { it.isNotEmpty() }

val releaseStoreFilePath = releaseProperty("ONEWALLET_RELEASE_STORE_FILE")
val releaseStorePassword = releaseProperty("ONEWALLET_RELEASE_STORE_PASSWORD")
val releaseKeyAlias = releaseProperty("ONEWALLET_RELEASE_KEY_ALIAS")
val releaseKeyPassword = releaseProperty("ONEWALLET_RELEASE_KEY_PASSWORD")

fun resolveReleaseFile(path: String): File {
    val candidate = File(path)
    return if (candidate.isAbsolute) candidate else File(project.rootDir, path)
}

val releaseStoreFile = releaseStoreFilePath?.let { resolveReleaseFile(it) }
val releaseSigningReady =
    releaseStoreFile != null &&
        releaseStoreFile.exists() &&
        releaseStoreFile.isFile &&
        releaseStoreFile.length() > 0L &&
        !releaseStorePassword.isNullOrBlank() &&
        !releaseKeyAlias.isNullOrBlank() &&
        !releaseKeyPassword.isNullOrBlank()

android {
    namespace = "com.joelpjoji.one.wallet"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    signingConfigs {
        if (releaseSigningReady) {
            create("oneWalletRelease") {
                storeFile = releaseStoreFile!!
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.joelpjoji.one.wallet"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            val isBundleReleaseTask = gradle.startParameter.taskNames.any {
                it.contains("bundle", ignoreCase = true) && it.contains("release", ignoreCase = true)
            }
            val requireReleaseSigning =
                isBundleReleaseTask ||
                    releaseProperty("ONEWALLET_REQUIRE_RELEASE_SIGNING")?.equals("true", ignoreCase = true) == true
            if (!releaseSigningReady) {
                if (requireReleaseSigning) {
                    throw GradleException(
                        "Release signing credentials are missing. Provide release-signing.properties.local " +
                            "or ONEWALLET_RELEASE_* environment variables for release bundle builds.",
                    )
                }
                logger.warn(
                    "WARNING: ONEWALLET_RELEASE_* signing credentials not configured; " +
                        "falling back to debug signing for non-bundle release verification build.",
                )
            }
            signingConfig = signingConfigs.getByName(
                if (releaseSigningReady) "oneWalletRelease" else "debug",
            )
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
        testOptions {
            unitTests.isIncludeAndroidResources = true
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

// Host-test packaging consumes Flutter assets that AGP does not infer as an input.
tasks.configureEach {
    if (name.startsWith("package") && name.endsWith("UnitTestForUnitTest")) {
        val variant = name.removePrefix("package").removeSuffix("UnitTestForUnitTest")
        dependsOn("copyFlutterAssets$variant")
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // Same Play Core version as the in_app_update plugin; streams download bytes.
    implementation("com.google.android.play:app-update:2.1.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.14.1")
    testImplementation("androidx.test:core:1.6.1")
}
