package ai.flutterclaw.fc_native.core

import android.content.Context
import android.content.SharedPreferences
import java.util.UUID

/**
 * What must be known before Dart runs: after a boot, for an alarm, or for a button of a
 * notification. Never a secret except [linkKey], which only protects this app from others.
 */
internal class Settings(context: Context) {
    val preferences: SharedPreferences =
        context.getSharedPreferences("ai.flutterclaw.fc_native", Context.MODE_PRIVATE)

    /**
     * Proves that an intent comes from us. The activity is exported, so every app can start it
     * with any extras.
     */
    val linkKey: String
        get() = preferences.getString(LINK_KEY, null) ?: UUID.randomUUID().toString().also {
            preferences.edit().putString(LINK_KEY, it).apply()
        }

    private companion object {
        const val LINK_KEY = "link_key"
    }
}
