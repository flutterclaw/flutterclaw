package ai.flutterclaw.fc_native.notices

import ai.flutterclaw.fc_native.NoticeEvent
import ai.flutterclaw.fc_native.NoticeOpened
import ai.flutterclaw.fc_native.NoticePressed
import ai.flutterclaw.fc_native.RunHidden
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.core.Settings
import android.util.Log
import androidx.core.content.edit
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

/**
 * What the user did with notifications, on its way to Dart.
 *
 * While Dart does not listen, events wait on disk: a button can start the process, and the system
 * may end it again before Dart runs. A pressed button stays there until Dart has done what it says
 * and confirmed it, whoever listens in between. Main thread only.
 */
internal class NoticeEvents(private val settings: Settings) {
    private val outbox: EventOutbox<NoticeEvent> =
        EventOutbox(stateOf = { (it as? NoticePressed)?.receipt }, onListener = ::giveWaiting)

    val events get() = outbox.events

    fun pressed(id: String, buttonId: String, text: String?, payload: String) {
        val event = NoticePressed(UUID.randomUUID().toString(), id, buttonId, text, payload)
        keep(encode(event).put(HANDED, if (outbox.isListening) 1 else 0))
        if (outbox.isListening) outbox.send(event)
    }

    fun opened(id: String, payload: String) = sendOrKeep(NoticeOpened(id, payload))

    fun hidden(id: String) = sendOrKeep(RunHidden(id))

    fun confirm(receipt: String) = store(stored().filterNot { it.optString(RECEIPT) == receipt })

    private fun sendOrKeep(event: NoticeEvent) = if (outbox.isListening) outbox.send(event) else keep(encode(event))

    private fun keep(record: JSONObject) = store((stored() + record).takeLast(CAPACITY))

    private fun giveWaiting() {
        val waiting = stored()
        // What cannot be finished may be what ends the app each time.
        val (given, givenUp) = waiting.partition { it.optInt(HANDED) < MOST_HANDED }
        if (givenUp.isNotEmpty()) Log.w("NoticeEvents", "Gave up on ${givenUp.size} pressed buttons")
        val events = given.mapNotNull(::decode)
        store(given.filter { it.has(RECEIPT) }.onEach { it.put(HANDED, it.optInt(HANDED) + 1) })
        events.forEach(outbox::send)
    }

    private fun stored(): List<JSONObject> {
        val all = JSONArray(settings.preferences.getString(WAITING, null) ?: "[]")
        return List(all.length(), all::getJSONObject)
    }

    /** At once: the system may end the process as soon as the button was heard. */
    private fun store(records: List<JSONObject>) = settings.preferences.edit(commit = true) {
        if (records.isEmpty()) remove(WAITING) else putString(WAITING, JSONArray(records).toString())
    }

    private fun encode(event: NoticeEvent): JSONObject = when (event) {
        is NoticeOpened -> record("opened", event.id).put(PAYLOAD, event.payload)
        is NoticePressed -> record("pressed", event.id).put(RECEIPT, event.receipt)
            .put(BUTTON, event.buttonId).putOpt(TEXT, event.text).put(PAYLOAD, event.payload)
        is RunHidden -> record("hidden", event.id)
    }

    private fun record(kind: String, id: String) = JSONObject().put(KIND, kind).put(ID, id)

    private fun decode(json: JSONObject): NoticeEvent? = when (json.getString(KIND)) {
        "opened" -> NoticeOpened(json.getString(ID), json.getString(PAYLOAD))
        "pressed" -> NoticePressed(
            json.getString(RECEIPT),
            json.getString(ID),
            json.getString(BUTTON),
            if (json.has(TEXT)) json.getString(TEXT) else null,
            json.getString(PAYLOAD),
        )
        "hidden" -> RunHidden(json.getString(ID))
        else -> null
    }

    private companion object {
        const val WAITING = "notices.waiting"
        const val CAPACITY = 100
        const val MOST_HANDED = 3
        const val KIND = "kind"
        const val ID = "id"
        const val RECEIPT = "receipt"
        const val HANDED = "handed"
        const val BUTTON = "button"
        const val TEXT = "text"
        const val PAYLOAD = "payload"
    }
}
