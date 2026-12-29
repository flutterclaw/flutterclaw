package ai.flutterclaw.fc_native.pill

import android.accessibilityservice.AccessibilityService

/** What the control of other apps, which belongs to the app, lets this package know. Main thread only. */
class OverApps {
    /** Null while it is off. Its windows lie above other apps without another permission. */
    var service: AccessibilityService? = null
        set(value) {
            if (field === value) return
            field = value
            onChanged()
        }

    /** While an agent operates the phone it has a bar of its own, and nothing of ours may be in its way. */
    var isOperated = false
        set(value) {
            if (field == value) return
            field = value
            onChanged()
        }

    internal var onChanged: () -> Unit = {}
}
