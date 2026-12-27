plugins {
    id("com.android.library") version "9.3.1"
}

layout.buildDirectory = file("../../build/journeys")

// The tests of a library are an app that tests itself. It can therefore stop, start and kill
// FlutterClaw, which tests inside of the app cannot.
android {
    namespace = "ai.flutterclaw.journeys"
    compileSdk = 37

    defaultConfig {
        minSdk = 26
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.uiautomator:uiautomator:2.4.1")
}
