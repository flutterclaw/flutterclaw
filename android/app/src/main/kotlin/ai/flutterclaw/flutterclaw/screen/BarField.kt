package ai.flutterclaw.flutterclaw.screen

import android.annotation.SuppressLint
import android.content.Context
import android.os.Build
import android.util.AttributeSet
import android.view.KeyEvent
import android.widget.EditText
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher

/**
 * A field that hears of Back. The bar has no activity that would, and which way the news takes
 * depends on the version of Android and on whether the keyboard is there.
 */
@SuppressLint("AppCompatCustomView") // The window of a service has no such theme.
internal class BarField(context: Context, attributes: AttributeSet?) : EditText(context, attributes) {
    private var forget: (() -> Unit)? = null

    /** Set only while Back is meant for this field. */
    var onBack: (() -> Unit)? = null
        set(value) {
            field = value
            forget?.invoke()
            forget = null
            if (value != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val system = findOnBackInvokedDispatcher() ?: return
                val callback = OnBackInvokedCallback { onBack?.invoke() }
                system.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, callback)
                forget = { system.unregisterOnBackInvokedCallback(callback) }
            }
        }

    /** Before the keyboard, which would go without a word on older versions. */
    override fun onKeyPreIme(keyCode: Int, event: KeyEvent): Boolean {
        val back = onBack
        if (keyCode != KeyEvent.KEYCODE_BACK || back == null) return super.onKeyPreIme(keyCode, event)
        if (event.action == KeyEvent.ACTION_UP) back()
        return true
    }
}
