package ai.flutterclaw.flutterclaw

import ai.flutterclaw.fc_native.ScreenProvider
import ai.flutterclaw.flutterclaw.screen.ScreenControl
import android.app.Application

/** Adds to fc_native what only this build has. */
class FullApplication : Application(), ScreenProvider {
    override val screen by lazy { ScreenControl(this) }
}
