package ai.flutterclaw.flutterclaw

import ai.flutterclaw.fc_native.engine.FcActivity
import android.os.Bundle
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen

/** The window of the app. Pinned icons and widgets of version 1 refer to it by this name. */
class MainActivity : FcActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        installSplashScreen()
        super.onCreate(savedInstanceState)
    }
}
