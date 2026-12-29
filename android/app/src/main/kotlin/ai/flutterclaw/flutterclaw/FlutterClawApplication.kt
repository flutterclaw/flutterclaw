package ai.flutterclaw.flutterclaw

import ai.flutterclaw.fc_native.ScreenProvider
import ai.flutterclaw.fc_native.pill.OverApps
import ai.flutterclaw.flutterclaw.screen.ScreenControl
import android.app.Application

/** Gives fc_native the control of other apps, whose windows and texts belong to the app. */
class FlutterClawApplication : Application(), ScreenProvider {
    override val overApps = OverApps()
    override val screen by lazy { ScreenControl(this, overApps) }
}
