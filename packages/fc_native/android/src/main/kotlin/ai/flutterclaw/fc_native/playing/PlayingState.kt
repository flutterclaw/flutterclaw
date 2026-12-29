package ai.flutterclaw.fc_native.playing

import ai.flutterclaw.fc_native.PlayingControl
import ai.flutterclaw.fc_native.PlayingNow
import ai.flutterclaw.fc_native.R
import android.graphics.Bitmap
import android.media.MediaMetadata
import android.media.session.PlaybackState

/** What is played in the words of a `MediaSession`. */
internal object PlayingState {
    fun metadata(now: PlayingNow, picture: Bitmap?): MediaMetadata = MediaMetadata.Builder()
        .putString(MediaMetadata.METADATA_KEY_TITLE, now.title)
        .putString(MediaMetadata.METADATA_KEY_ARTIST, now.artist)
        // Without a length there is no bar to move along.
        .putLong(MediaMetadata.METADATA_KEY_DURATION, now.lengthMillis ?: -1)
        .apply { if (picture != null) putBitmap(MediaMetadata.METADATA_KEY_ART, picture) }
        .build()

    /** Android counts on from here by itself, as fast as [PlayingNow.speed] says. */
    fun of(now: PlayingNow): PlaybackState {
        val state = if (now.isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED
        var actions = PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_STOP
        if (now.lengthMillis != null) {
            actions = actions or PlaybackState.ACTION_SEEK_TO or
                PlaybackState.ACTION_REWIND or PlaybackState.ACTION_FAST_FORWARD
        }
        val builder = PlaybackState.Builder()
            .setState(state, now.placeMillis, now.speed.toFloat())
            .setActions(actions)
        // Android 13 and later draw these beside the button they know, and not those of the notice.
        for (extra in extras(now)) builder.addCustomAction(extra.control.name, extra.label, extra.icon)
        return builder.build()
    }

    class Extra(val control: PlayingControl, val label: String, val icon: Int)

    /** In the order of the system: before the button to play, after it, and at the end. */
    fun extras(now: PlayingNow): List<Extra> = buildList {
        if (now.lengthMillis != null) {
            add(Extra(PlayingControl.BACK, now.labels.back, R.drawable.fc_sound_back))
            add(Extra(PlayingControl.FORWARD, now.labels.forward, R.drawable.fc_sound_forward))
        }
        add(Extra(PlayingControl.STOP, now.labels.stop, R.drawable.fc_sound_stop))
    }
}
