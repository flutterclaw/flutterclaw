package ai.flutterclaw.fc_native.surfaces

import ai.flutterclaw.fc_native.FcNative
import ai.flutterclaw.fc_native.NativeLaunchKind
import ai.flutterclaw.fc_native.NativeTint
import ai.flutterclaw.fc_native.NativeWidgetState
import ai.flutterclaw.fc_native.R
import ai.flutterclaw.fc_native.core.Settings
import ai.flutterclaw.fc_native.engine.OpenIntents
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.text.format.DateUtils
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import androidx.core.content.edit
import java.text.NumberFormat
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * The widget on the home screen. Its state is stored, because the launcher asks for it when it
 * likes and Dart does not run then.
 */
internal class HomeWidget(
    private val context: Context,
    private val settings: Settings,
    private val openIntents: OpenIntents,
) {
    private val widgets = AppWidgetManager.getInstance(context)

    fun update(state: NativeWidgetState) {
        val json = encode(state).toString()
        if (json == settings.preferences.getString(STATE, null)) return
        settings.preferences.edit { putString(STATE, json) }
        val ids = widgets.getAppWidgetIds(ComponentName(context, HomeWidgetProvider::class.java))
        if (ids.isNotEmpty()) draw(ids)
    }

    fun draw(ids: IntArray) {
        val state = state
        for (id in ids) widgets.updateAppWidget(id, views(id, state))
    }

    /** Null when Dart has not said anything yet, or only an older version of the app has. */
    val state: NativeWidgetState?
        get() = try {
            settings.preferences.getString(STATE, null)?.let { decode(JSONObject(it)) }
        } catch (_: JSONException) {
            null
        }

    /** For the size the user chose. The launcher itself switches between them where it can. */
    private fun views(id: Int, state: NativeWidgetState?): RemoteViews {
        if (Build.VERSION.SDK_INT >= 31) {
            return RemoteViews(
                mapOf(
                    SizeF(110f, 40f) to layout(R.layout.fc_widget_small, state),
                    SizeF(WIDE_DP.toFloat(), 40f) to layout(R.layout.fc_widget_wide, state),
                ),
            )
        }
        val width = widgets.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH)
        return layout(if (width >= WIDE_DP) R.layout.fc_widget_wide else R.layout.fc_widget_small, state)
    }

    fun layout(layout: Int, state: NativeWidgetState?): RemoteViews {
        val views = RemoteViews(context.packageName, layout)
        views.setOnClickPendingIntent(
            R.id.fc_widget,
            openIntents.pending(
                if (state != null && state.waiting > 0) {
                    OpenIntents.Target.Place(NativeLaunchKind.INBOX, null, null)
                } else {
                    OpenIntents.Target.App
                },
            ),
        )
        if (layout == R.layout.fc_widget_wide) {
            button(views, R.id.fc_widget_ask, NativeLaunchKind.ASK)
            button(views, R.id.fc_widget_talk, NativeLaunchKind.TALK)
        }
        // Without a state Dart never ran, and the layout shows its own words.
        if (state != null) fill(views, layout, state)
        return views
    }

    private fun button(views: RemoteViews, id: Int, kind: NativeLaunchKind) =
        views.setOnClickPendingIntent(id, openIntents.pending(OpenIntents.Target.Place(kind, null, null)))

    private fun fill(views: RemoteViews, layout: Int, state: NativeWidgetState) {
        val waits = state.waiting > 0
        views.setTextViewText(R.id.fc_widget_title, state.title)
        views.setTextViewText(R.id.fc_widget_line, state.line)
        views.setViewVisibility(R.id.fc_widget_line, if (state.line.isBlank()) View.GONE else View.VISIBLE)

        views.setViewVisibility(R.id.fc_widget_waiting, if (waits) View.VISIBLE else View.GONE)
        views.setTextViewText(R.id.fc_widget_waiting, NumberFormat.getInstance().format(state.waiting))
        tint(views, R.id.fc_widget_waiting, "setTextColor", state.attention)

        if (state.orbColors.size == 3) {
            val size = (ORB_DP * context.resources.displayMetrics.density).toInt()
            val ring = if (waits) state.attention.now(context) else null
            views.setImageViewBitmap(R.id.fc_widget_orb, Orb.draw(size, state.orbColors.map { it.toInt() }, ring))
        }

        val next = state.nextRoutine
        val nextAt = state.nextRoutineAtMillis
        val hasNext = next != null && nextAt != null
        views.setViewVisibility(R.id.fc_widget_next, if (hasNext) View.VISIBLE else View.GONE)
        if (hasNext) views.setTextViewText(R.id.fc_widget_next_text, "${time(nextAt)} $next")

        if (layout != R.layout.fc_widget_wide) return
        views.setTextViewText(R.id.fc_widget_ask_label, state.askLabel)
        views.setTextViewText(R.id.fc_widget_talk_label, state.talkLabel)
        tint(views, R.id.fc_widget_ask_icon, "setColorFilter", state.accent)
        tint(views, R.id.fc_widget_talk_icon, "setColorFilter", state.accent)
    }

    /** Nothing updates the widget at midnight, so it names the day instead of "today". */
    private fun time(millis: Long): String {
        val isSoon = millis - System.currentTimeMillis() < DateUtils.DAY_IN_MILLIS
        val day = if (isSoon) 0 else DateUtils.FORMAT_SHOW_WEEKDAY or DateUtils.FORMAT_ABBREV_WEEKDAY
        return DateUtils.formatDateTime(context, millis, DateUtils.FORMAT_SHOW_TIME or day)
    }

    /** From Android 12 on the launcher follows light and dark by itself. */
    private fun tint(views: RemoteViews, id: Int, method: String, tint: NativeTint) {
        if (Build.VERSION.SDK_INT >= 31) {
            views.setColorInt(id, method, tint.light.toInt(), tint.dark.toInt())
        } else {
            views.setInt(id, method, tint.now(context))
        }
    }

    private fun encode(state: NativeWidgetState) = JSONObject()
        .put("title", state.title)
        .put("line", state.line)
        .put("waiting", state.waiting)
        .putOpt("next", state.nextRoutine)
        .putOpt("nextAt", state.nextRoutineAtMillis)
        .put("ask", state.askLabel)
        .put("talk", state.talkLabel)
        .put("orb", JSONArray(state.orbColors))
        .put("accent", JSONArray(listOf(state.accent.light, state.accent.dark)))
        .put("attention", JSONArray(listOf(state.attention.light, state.attention.dark)))

    private fun decode(json: JSONObject): NativeWidgetState {
        val orb = json.getJSONArray("orb")
        fun tint(key: String) = json.getJSONArray(key).let { NativeTint(it.getLong(0), it.getLong(1)) }
        return NativeWidgetState(
            title = json.getString("title"),
            line = json.getString("line"),
            waiting = json.getLong("waiting"),
            nextRoutine = if (json.has("next")) json.getString("next") else null,
            nextRoutineAtMillis = if (json.has("nextAt")) json.getLong("nextAt") else null,
            askLabel = json.getString("ask"),
            talkLabel = json.getString("talk"),
            orbColors = List(orb.length()) { orb.getLong(it) },
            accent = tint("accent"),
            attention = tint("attention"),
        )
    }

    /** What the user calls talking to an agent, once Dart has said it. */
    val talkLabel: String?
        get() = state?.talkLabel

    private companion object {
        const val STATE = "widget"
        const val ORB_DP = 40

        /** From here on there is room for the two buttons. */
        const val WIDE_DP = 250
    }
}

/** The color for the light or the dark appearance, whichever the phone has. */
internal fun NativeTint.now(context: Context): Int {
    val night = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
    return (if (night == Configuration.UI_MODE_NIGHT_YES) dark else light).toInt()
}

internal class HomeWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) =
        FcNative.of(context).widget.draw(ids)

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) =
        FcNative.of(context).widget.draw(intArrayOf(id))
}
