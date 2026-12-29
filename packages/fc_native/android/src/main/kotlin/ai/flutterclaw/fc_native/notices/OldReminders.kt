package ai.flutterclaw.fc_native.notices

import ai.flutterclaw.fc_native.R
import android.content.Context
import android.util.Log
import androidx.core.content.edit
import java.time.DateTimeException
import java.time.LocalDateTime
import java.time.ZoneId
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * The reminders of version 1. The plugin it used for them kept a list in preferences of its own, and
 * its alarms have nobody to ring for any more.
 */
internal class OldReminders(private val context: Context) {
    private val preferences get() = context.getSharedPreferences(NAME, Context.MODE_PRIVATE)

    /** Null when there is no list. */
    fun read(): List<Reminder>? {
        val text = preferences.getString(NAME, null) ?: return null
        return try {
            val list = JSONArray(text)
            (0 until list.length()).mapNotNull { list.optJSONObject(it)?.let(::reminder) }
        } catch (error: JSONException) {
            Log.w(TAG, "The old reminders cannot be read", error)
            emptyList()
        }
    }

    fun forget() = preferences.edit { clear() }

    private fun reminder(json: JSONObject): Reminder? = try {
        val at = LocalDateTime.parse(json.getString("scheduledDateTime"))
            .atZone(ZoneId.of(json.getString("timeZoneName")))
        Reminder(
            notice = Reminder.notice(
                id = "reminder:v1-${json.getInt("id")}",
                title = json.optString("title"),
                body = json.optString("body"),
                hiddenText = context.getString(R.string.fc_topic_reminders),
            ),
            atMillis = at.toInstant().toEpochMilli(),
            time = null,
            weekdays = emptySet(),
            details = "",
        )
    } catch (error: JSONException) {
        skipped(error)
    } catch (error: DateTimeException) {
        skipped(error)
    }

    private fun skipped(error: Exception): Reminder? {
        Log.w(TAG, "An old reminder cannot be read", error)
        return null
    }

    private companion object {
        const val TAG = "FcReminders"

        /** Of the file and of the entry in it. */
        const val NAME = "scheduled_notifications"
    }
}
