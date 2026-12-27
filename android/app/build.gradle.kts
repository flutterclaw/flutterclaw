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

    // `play` follows the rules of Google Play. `full` is for GitHub and F-Droid and adds what
    // those rules forbid: the Linux sandbox, operating other apps, location in the background and
    // photos. Both have the same id, so that a phone can change from one to the other.
    flavorDimensions += "store"
    productFlavors {
        create("play") { dimension = "store" }
        create("full") { dimension = "store" }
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
        }
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true
        unitTests.all { it.testLogging.exceptionFormat = TestExceptionFormat.FULL }
    }
}

androidComponents {
    // Flutter asks for `assembleDebug` when nobody names a flavor. Building both would take twice
    // as long, so that means `full` for an app and `play` for a bundle, which only the store takes.
    val unnamed = gradle.startParameter.taskNames
        .mapNotNull { Regex("(?:.*:)?(assemble|bundle|install)(Debug|Profile|Release)").matchEntire(it) }
    if (unnamed.isNotEmpty()) {
        val wanted = if (unnamed.any { it.groupValues[1] == "bundle" }) "play" else "full"
        beforeVariants { variant ->
            variant.enable = variant.productFlavors.any { it.second == wanted }
        }
    }

    onVariants { variant ->
        val hasSandbox = variant.productFlavors.any { it.second == "full" }
        // The sandbox starts libproot.so as a program, for which it must exist as a file. Without
        // that need the libraries stay in the APK, and the installed app is smaller.
        // Its source is https://github.com/termux/proot at 60df4f2a. Older ones let a hard link that
        // fails move files of the app, which SandboxBoundaryTest checks.
        variant.packaging.jniLibs.useLegacyPackaging.set(hasSandbox)
        if (!hasSandbox) variant.packaging.jniLibs.excludes.add("**/libfcproc.so")
    }
}

// Flutter looks for the result under a name without a flavor when it asked for none.
for (type in listOf("Debug", "Profile", "Release")) {
    val outputs = layout.buildDirectory.dir("outputs")
    tasks.matching { it.name == "assemble$type" }.configureEach {
        doLast {
            val apks = outputs.get().dir("flutter-apk").asFile
            val suffix = "-full-${type.lowercase()}.apk"
            apks.listFiles().orEmpty().filter { it.name.endsWith(suffix) }.forEach {
                it.copyTo(File(apks, it.name.replace("-full-", "-")), overwrite = true)
            }
        }
    }
    tasks.matching { it.name == "bundle$type" }.configureEach {
        doLast {
            val bundles = outputs.get().dir("bundle").asFile
            val name = type.lowercase()
            File(bundles, "play$type/app-play-$name.aab")
                .copyTo(File(bundles, "$name/app-$name.aab"), overwrite = true)
        }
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
    "fullImplementation"("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    "testFullImplementation"(kotlin("test-junit"))
    "testFullImplementation"("androidx.test:core-ktx:1.7.0")
    "testFullImplementation"("org.robolectric:robolectric:4.18.1")
}
