import java.util.Properties
import org.gradle.api.tasks.testing.logging.TestExceptionFormat

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The key for releases: `android/key.properties`, which git ignores.
val keyFile = rootProject.file("key.properties")
val key = Properties().apply { if (keyFile.exists()) keyFile.inputStream().use(::load) }

// For machines that only test release builds:
// -PallowDebugSigning=true or ORG_GRADLE_PROJECT_allowDebugSigning=true
val allowsDebugSigning = providers.gradleProperty("allowDebugSigning").orNull == "true"

// For a release that is only tried out: it has another id and another name, so it is installed beside
// the app of the user and does not touch its data. -Pbeside=true or ORG_GRADLE_PROJECT_beside=true
val standsBeside = providers.gradleProperty("beside").orNull == "true"

android {
    namespace = "ai.flutterclaw.flutterclaw"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "ai.flutterclaw.flutterclaw"
        // The oldest version with Health Connect and notification channels.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64")
        }
    }

    packaging {
        // The sandbox starts libproot.so as a program, for which it must exist as a file: Android
        // unpacks the libraries when it installs, from an APK and from an App Bundle alike.
        // Its source is https://github.com/termux/proot at 60df4f2a. Older ones let a hard link that
        // fails move files of the app, which SandboxBoundaryTest checks.
        jniLibs.useLegacyPackaging = true
    }

    signingConfigs {
        if (keyFile.exists()) {
            create("release") {
                storeFile = file(key.getProperty("storeFile"))
                storePassword = key.getProperty("storePassword")
                keyAlias = key.getProperty("keyAlias")
                keyPassword = key.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
                ?: signingConfigs.getByName("debug").takeIf { allowsDebugSigning }
            if (standsBeside) applicationIdSuffix = ".beside"
        }
    }

    if (standsBeside) sourceSets.getByName("release").res.srcDir("src/beside/res")

    testOptions {
        unitTests.isIncludeAndroidResources = true
        unitTests.all { it.testLogging.exceptionFormat = TestExceptionFormat.FULL }
    }
}

// A release without its key could never update an installed app. Better no release than that one.
gradle.taskGraph.whenReady {
    val isRelease = allTasks.any {
        it.project == project && it.name.matches(Regex("(package|sign).*Release(Bundle)?"))
    }
    if (isRelease && !keyFile.exists() && !allowsDebugSigning) {
        throw GradleException(
            "There is no android/key.properties to sign the release with. " +
                "Build with -PallowDebugSigning=true if this is only a test.",
        )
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation("androidx.core:core-ktx:1.20.0")
    // Shows the start screen of Android 12 on older versions too.
    implementation("androidx.core:core-splashscreen:1.2.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    testImplementation(kotlin("test-junit"))
    testImplementation("androidx.test:core-ktx:1.7.0")
    testImplementation("org.robolectric:robolectric:4.18.1")
}
