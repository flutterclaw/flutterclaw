package ai.flutterclaw.fc_native.surfaces

import ai.flutterclaw.fc_native.FcNative
import ai.flutterclaw.fc_native.NativeLaunchKind
import ai.flutterclaw.fc_native.engine.OpenIntents
import android.annotation.SuppressLint
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/** The quick settings tile that starts to talk to the agent. */
internal class TalkTile : TileService() {
    override fun onStartListening() {
        val tile = qsTile ?: return
        FcNative.of(this).widget.talkLabel?.let { tile.label = it }
        // It is a button, not a switch, and never looks switched on.
        tile.state = Tile.STATE_INACTIVE
        tile.updateTile()
    }

    override fun onClick() = if (isLocked) unlockAndRun(::open) else open()

    @SuppressLint("StartActivityAndCollapseDeprecated") // The new one exists since Android 14.
    private fun open() {
        val target = OpenIntents.Target.Place(NativeLaunchKind.TALK, null, null)
        val intents = FcNative.of(this).openIntents
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(intents.pending(target))
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(intents.intent(target))
        }
    }
}
