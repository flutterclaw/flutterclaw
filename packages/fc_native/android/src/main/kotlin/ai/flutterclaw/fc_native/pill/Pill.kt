package ai.flutterclaw.fc_native.pill

import ai.flutterclaw.fc_native.PillEvent
import ai.flutterclaw.fc_native.PillHidden
import ai.flutterclaw.fc_native.PillHostApi
import ai.flutterclaw.fc_native.WorkPill
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.core.Settings
import ai.flutterclaw.fc_native.engine.OpenIntents
import ai.flutterclaw.fc_native.engine.UiState
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Handler
import android.os.PowerManager
import android.view.View
import android.view.WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY
import android.view.WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
import androidx.core.content.ContextCompat

/**
 * What an agent does, at the edge of the screen while the user is in another app. The window is
 * there only as long as they can and should see it: not above the lock screen, not above our own
 * app, and not while an agent operates the phone. Main thread only.
 */
internal class Pill(
    private val context: Context,
    private val main: Handler,
    private val settings: Settings,
    private val ui: UiState,
    private val openIntents: OpenIntents,
    private val overApps: OverApps,
) : PillHostApi {
    private val outbox = EventOutbox<PillEvent>(keepsUnheard = false)
    private var current: WorkPill? = null

    /** Waits until the one before has shown how it ended. */
    private var next: WorkPill? = null
    private var isEnded = false
    private val goOn = Runnable { takeNext() }

    /** The user swiped it away, and Dart may not have heard of it yet. */
    private var swept: String? = null
    private var window: PillWindow? = null

    /** Null while there is nothing to show, so that the screen wakes nobody for it. */
    private var screen: BroadcastReceiver? = null

    private val listener = object : PillWindow.Listener {
        override fun tapped() {
            val pill = current ?: return
            val target = OpenIntents.Target.Notice(pill.id, pill.payload)
            // The system lets those do it at any time that may show themselves above others.
            (overApps.service ?: context).startActivity(openIntents.intent(target))
        }

        override fun swept() {
            val pill = current ?: return
            swept = pill.id
            outbox.send(PillHidden(pill.id))
            // The window is still busy with the finger.
            main.post { if (current?.id == pill.id) takeNext() }
        }

        override fun moved(place: PillPlace) = place.save(settings.preferences)

        // Not while the system goes through the views that would be taken away.
        override fun outdated() {
            main.post {
                close()
                refresh()
            }
        }
    }

    init {
        overApps.onChanged = {
            // A window belongs to the service that opened it.
            close()
            refresh()
        }
        ui.listen(
            object : UiState.Listener {
                override fun onForeground(isForeground: Boolean) = refresh()
            },
        )
    }

    override fun events() = outbox.events

    override fun isAllowed() = overApps.service != null || android.provider.Settings.canDrawOverlays(context)

    override fun show(pill: WorkPill): Boolean {
        if (pill.id == swept) return true
        when {
            !isEnded -> set(pill)
            pill.id != current?.id -> next = pill
        }
        return isAllowed()
    }

    override fun end(pill: WorkPill) {
        if (next?.id == pill.id) next = null
        if (current?.id != pill.id || isEnded) return
        // Nobody wants to know it later.
        if (window == null) return takeNext()
        isEnded = true
        set(pill)
        main.postDelayed(goOn, LINGER_MILLIS)
    }

    override fun hide() {
        next = null
        takeNext()
    }

    private fun takeNext() {
        main.removeCallbacks(goOn)
        isEnded = false
        set(next.also { next = null })
    }

    private fun set(pill: WorkPill?) {
        current = pill
        watch(pill != null)
        refresh()
    }

    private fun refresh() {
        val pill = current
        if (pill == null || !isVisible()) return close()
        (window ?: open())?.show(pill)
    }

    private fun isVisible() = !ui.isForeground && !overApps.isOperated && isAllowed() &&
        context.getSystemService(PowerManager::class.java).isInteractive &&
        !context.getSystemService(KeyguardManager::class.java).isKeyguardLocked

    private fun open(): PillWindow? {
        val service = overApps.service
        val isRightToLeft = context.resources.configuration.layoutDirection == View.LAYOUT_DIRECTION_RTL
        return PillWindow(
            service ?: context,
            if (service == null) TYPE_APPLICATION_OVERLAY else TYPE_ACCESSIBILITY_OVERLAY,
            PillPlace.load(settings.preferences, isRightToLeft),
            listener,
        ).takeIf { it.open() }.also { window = it }
    }

    private fun close() {
        window?.close()
        window = null
    }

    /** Hears when the phone is locked and unlocked, only while there is something to show. */
    private fun watch(isWanted: Boolean) {
        if (isWanted == (screen != null)) return
        screen?.let(context::unregisterReceiver)
        screen = if (!isWanted) null else object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = refresh()
        }.also {
            val news = IntentFilter(Intent.ACTION_SCREEN_OFF).apply {
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_USER_PRESENT)
            }
            ContextCompat.registerReceiver(context, it, news, ContextCompat.RECEIVER_NOT_EXPORTED)
        }
    }

    companion object {
        /** Long enough to notice how it ended. */
        const val LINGER_MILLIS = 3_500L
    }
}
