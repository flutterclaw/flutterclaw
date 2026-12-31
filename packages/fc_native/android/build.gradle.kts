import org.gradle.api.tasks.testing.logging.TestExceptionFormat

group = "ai.flutterclaw.fc_native"
version = "2.0.0"

buildscript {
    val kotlinVersion = "2.4.20"
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:9.3.1")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:$kotlinVersion")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

android {
    namespace = "ai.flutterclaw.fc_native"
    compileSdk = 37
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        minSdk = 26
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64")
        }
    }

    // The helper that starts commands of the sandbox.
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    buildFeatures {
        buildConfig = false
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            all { test ->
                test.maxHeapSize = "1200m"
                test.testLogging.exceptionFormat = TestExceptionFormat.FULL
                // Set by scripts/ci/sandbox-conformance.sh. Without them those tests are skipped.
                for (name in listOf("fcproc.library", "fc.sandbox.directory", "fc.sandbox.proot")) {
                    val value = providers.gradleProperty(name).orNull ?: continue
                    test.systemProperty(name, value)
                    test.outputs.upToDateWhen { false }
                }
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("androidx.activity:activity:1.13.1")
    implementation("androidx.core:core-ktx:1.20.0")
    // FlutterFragmentActivity, which the plugins for health data and biometrics ask for.
    implementation("androidx.fragment:fragment:1.9.2")
    // Gemini Nano, the model that Android brings with it on some phones.
    implementation("com.google.mlkit:genai-prompt:1.0.0")
    // Runs the open models that the user downloads.
    implementation("com.google.ai.edge.litertlm:litertlm-android:0.21.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    testImplementation(kotlin("test-junit"))
    testImplementation("androidx.test:core-ktx:1.7.0")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.11.0")
    testImplementation("org.robolectric:robolectric:4.18.1")
}
