// A build of its own, so that the app does not know about it:
// android/gradlew -p android/journeys assembleDebugAndroidTest
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "journeys"
