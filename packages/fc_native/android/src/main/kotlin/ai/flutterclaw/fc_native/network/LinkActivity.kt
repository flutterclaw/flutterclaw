package ai.flutterclaw.fc_native.network

import ai.flutterclaw.fc_native.FcNative
import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * Receives links with the scheme of the app and passes them on. Never visible.
 *
 * The browser opens a link in the task of the page it was on, and that can be a tab above our
 * own window. If the window took the link itself, there would then be two of them.
 */
internal class LinkActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent.action == Intent.ACTION_VIEW) {
            val native = FcNative.of(this)
            intent.dataString?.let(native.launches::openLink)
            // Closes the tab as well, because it lies above the window.
            startActivity(
                native.launches.window()
                    .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            )
        }
        finish()
    }
}
