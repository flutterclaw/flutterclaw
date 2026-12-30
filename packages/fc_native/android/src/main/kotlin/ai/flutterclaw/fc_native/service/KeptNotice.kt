package ai.flutterclaw.fc_native.service

import ai.flutterclaw.fc_native.NativeServiceNotice
import ai.flutterclaw.fc_native.NativeTint
import ai.flutterclaw.fc_native.R
import ai.flutterclaw.fc_native.core.Settings
import ai.flutterclaw.fc_native.surfaces.HomeWidget
import android.content.Context
import android.util.Log
import androidx.core.content.edit
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * The last words of the permanent notification that stay true. After a boot it must be there within
 * seconds, and Dart needs longer than that.
 */
internal class KeptNotice(
    private val context: Context,
    private val settings: Settings,
    private val widget: HomeWidget,
) {
    fun read(): NativeServiceNotice {
        val json = settings.preferences.getString(NOTICE, null) ?: return first()
        return try {
            decode(JSONObject(json))
        } catch (error: JSONException) {
            Log.w("KeptNotice", "The words of the service cannot be read", error)
            first()
        }
    }

    /** Without what comes next: the phone may be off when that time comes. */
    fun write(notice: NativeServiceNotice) =
        settings.preferences.edit { putString(NOTICE, encode(notice).toString()) }

    /** Dart has never said any, or an earlier version of the app has. The widget knows the agent. */
    private fun first(): NativeServiceNotice {
        val preferences = settings.preferences
        if (OF_EARLIER_VERSIONS.any(preferences::contains)) {
            preferences.edit { OF_EARLIER_VERSIONS.forEach(::remove) }
        }
        val shown = widget.state
        return NativeServiceNotice(
            title = shown?.title ?: context.applicationInfo.loadLabel(context.packageManager).toString(),
            text = context.getString(R.string.fc_service_text),
            usesMicrophone = false,
            isLasting = true,
            askLabel = shown?.askLabel,
            talkLabel = shown?.talkLabel,
            orbColors = shown?.orbColors.orEmpty(),
            tint = shown?.accent,
        )
    }

    private fun encode(notice: NativeServiceNotice) = JSONObject()
        .put(TITLE, notice.title)
        .put(TEXT, notice.publicText ?: notice.text)
        .putOpt(ASK, notice.askLabel)
        .putOpt(TALK, notice.talkLabel)
        .putOpt(AGENT, notice.agentId)
        .put(ORB, JSONArray(notice.orbColors))
        .putOpt(TINT, notice.tint?.let { JSONArray(listOf(it.light, it.dark)) })

    private fun decode(json: JSONObject): NativeServiceNotice {
        fun text(key: String) = if (json.has(key)) json.getString(key) else null
        val orb = json.getJSONArray(ORB)
        return NativeServiceNotice(
            title = json.getString(TITLE),
            text = json.getString(TEXT),
            usesMicrophone = false,
            isLasting = true,
            askLabel = text(ASK),
            talkLabel = text(TALK),
            agentId = text(AGENT),
            orbColors = List(orb.length(), orb::getLong),
            tint = json.optJSONArray(TINT)?.let { NativeTint(it.getLong(0), it.getLong(1)) },
        )
    }

    private companion object {
        const val NOTICE = "service.notice"
        const val TITLE = "title"
        const val TEXT = "text"
        const val ASK = "ask"
        const val TALK = "talk"
        const val AGENT = "agent"
        const val ORB = "orb"
        const val TINT = "tint"

        val OF_EARLIER_VERSIONS = listOf("service.title", "service.text", "service.stop")
    }
}
