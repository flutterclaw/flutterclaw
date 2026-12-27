package ai.flutterclaw.flutterclaw

import android.app.Activity
import android.app.AlertDialog
import android.os.Bundle

/**
 * Health Connect opens this when the user asks why the app wants to read health data. It works
 * without the rest of the app, which the user may not have set up yet.
 */
class HealthRationaleActivity : Activity() {
    private var dialog: AlertDialog? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        dialog = AlertDialog.Builder(this)
            .setTitle(R.string.health_title)
            .setMessage(R.string.health_rationale)
            .setPositiveButton(android.R.string.ok, null)
            .setOnDismissListener { finish() }
            .show()
    }

    override fun onDestroy() {
        dialog?.setOnDismissListener(null)
        dialog?.dismiss()
        super.onDestroy()
    }
}
