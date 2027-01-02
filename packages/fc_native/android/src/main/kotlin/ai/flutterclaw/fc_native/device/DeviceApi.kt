package ai.flutterclaw.fc_native.device

import ai.flutterclaw.fc_native.ClockAlarm
import ai.flutterclaw.fc_native.ClockSupport
import ai.flutterclaw.fc_native.DeviceHostApi
import ai.flutterclaw.fc_native.DevicePermission
import ai.flutterclaw.fc_native.MediaKey
import ai.flutterclaw.fc_native.MotionPeriod
import ai.flutterclaw.fc_native.PhotoData
import ai.flutterclaw.fc_native.Reminder
import ai.flutterclaw.fc_native.ReminderList
import ai.flutterclaw.fc_native.ReminderQuery
import ai.flutterclaw.fc_native.StepCount
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.Permissions
import ai.flutterclaw.fc_native.core.reporting
import ai.flutterclaw.fc_native.engine.ActivityCalls
import ai.flutterclaw.fc_native.engine.UiState
import android.Manifest.permission.ACTIVITY_RECOGNITION
import android.Manifest.permission.READ_EXTERNAL_STORAGE
import android.Manifest.permission.READ_MEDIA_IMAGES
import android.Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.view.KeyEvent
import androidx.activity.result.contract.ActivityResultContracts.RequestMultiplePermissions
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** What agents can use on the phone. */
internal class DeviceApi(
    private val context: Context,
    private val ui: UiState,
    private val calls: ActivityCalls,
    private val permissions: Permissions,
    private val steps: Steps,
    private val clock: ClockApp = ClockApp(context),
) : DeviceHostApi {
    private val photos = Photos(context)
    private val torch = Torch(context)

    // region Alarms

    override suspend fun clock() = ClockSupport(
        alarms = clock.hasAlarms,
        timers = clock.hasTimers,
        canList = false,
        canCancel = false,
        permission = DevicePermission.GRANTED,
    )

    override suspend fun requestClock() = DevicePermission.GRANTED

    /** Null, because only the clock app knows what became of it. */
    override suspend fun setAlarm(alarm: ClockAlarm): String? {
        open(reporting { clock.alarm(alarm) })
        return null
    }

    override suspend fun startTimer(seconds: Long, label: String): String? {
        open(clock.timer(seconds, label))
        return null
    }

    override suspend fun alarms(): List<ClockAlarm> = throw noClockAccess()

    override suspend fun cancelAlarm(id: String) = throw noClockAccess()

    private fun noClockAccess() = Failures.unsupported("Android does not tell apps about alarms")

    // endregion
    // region Reminders

    // Android has no store for reminders that apps share.

    override suspend fun remindersPermission() = DevicePermission.UNSUPPORTED

    override suspend fun requestReminders() = DevicePermission.UNSUPPORTED

    override suspend fun reminderLists(): List<ReminderList> = throw noReminders()

    override suspend fun reminders(query: ReminderQuery): List<Reminder> = throw noReminders()

    override suspend fun reminder(id: String): Reminder? = throw noReminders()

    override suspend fun saveReminder(reminder: Reminder): Reminder = throw noReminders()

    override suspend fun deleteReminder(id: String) = throw noReminders()

    private fun noReminders() = Failures.unsupported("Android has no reminders")

    // endregion
    // region Photos

    /** With the choice "some photos" only the last of them is granted. */
    private val photoPermissions = when {
        Build.VERSION.SDK_INT >= 34 -> arrayOf(READ_MEDIA_IMAGES, READ_MEDIA_VISUAL_USER_SELECTED)
        Build.VERSION.SDK_INT >= 33 -> arrayOf(READ_MEDIA_IMAGES)
        else -> arrayOf(READ_EXTERNAL_STORAGE)
    }

    override suspend fun photosPermission() = limitedPhotos(permissions.state(*photoPermissions))

    override suspend fun requestPhotos() = limitedPhotos(request("photos", photoPermissions))

    private fun limitedPhotos(state: DevicePermission) =
        if (state == DevicePermission.GRANTED && !permissions.isGranted(photoPermissions.first())) {
            DevicePermission.LIMITED
        } else {
            state
        }

    override suspend fun latestPhotos(limit: Long, maxSize: Long, quality: Long): List<PhotoData> {
        when (photosPermission()) {
            DevicePermission.GRANTED, DevicePermission.LIMITED -> Unit
            DevicePermission.UNSUPPORTED -> throw Failures.unsupported("This build does not read photos")
            else -> throw Failures.permission("Reading photos is not allowed")
        }
        return withContext(Dispatchers.IO) {
            reporting { photos.latest(limit.toInt(), maxSize.toInt(), quality.toInt()) }
        }
    }

    override suspend fun copyPicture(path: String, maxSize: Long, quality: Long): ByteArray? =
        withContext(Dispatchers.IO) {
            reporting { photos.copy(path, maxSize.toInt(), quality.toInt()) }
        }

    // endregion
    // region Motion

    override suspend fun motionPermission() = when {
        !steps.isSupported -> DevicePermission.UNSUPPORTED
        Build.VERSION.SDK_INT < 29 -> DevicePermission.GRANTED
        else -> permissions.state(ACTIVITY_RECOGNITION)
    }

    override suspend fun requestMotion() =
        if (!steps.isSupported || Build.VERSION.SDK_INT < 29) {
            motionPermission()
        } else {
            request("motion", arrayOf(ACTIVITY_RECOGNITION))
        }

    override suspend fun motionHistory(fromMillis: Long, toMillis: Long, limit: Long): List<MotionPeriod> =
        throw Failures.unsupported("Android keeps no history of how the user moved")

    override suspend fun steps(fromMillis: Long, toMillis: Long) =
        StepCount(steps.count(fromMillis, toMillis), null, null, null)

    // endregion
    // region Actions

    override suspend fun pressMediaKey(key: MediaKey) {
        val code = when (key) {
            MediaKey.PLAY_PAUSE -> KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
            MediaKey.PLAY -> KeyEvent.KEYCODE_MEDIA_PLAY
            MediaKey.PAUSE -> KeyEvent.KEYCODE_MEDIA_PAUSE
            MediaKey.NEXT -> KeyEvent.KEYCODE_MEDIA_NEXT
            MediaKey.PREVIOUS -> KeyEvent.KEYCODE_MEDIA_PREVIOUS
            MediaKey.STOP -> KeyEvent.KEYCODE_MEDIA_STOP
        }
        val audio = context.getSystemService(AudioManager::class.java)
        audio.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
        audio.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
    }

    override suspend fun volume(level: Double?): Double? = reporting {
        val audio = context.getSystemService(AudioManager::class.java)
        val most = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (audio.isVolumeFixed || most <= 0) return@reporting null
        if (level != null) {
            val steps = (level.coerceIn(0.0, 1.0) * most).roundToInt()
            // The user sees that somebody changed it.
            audio.setStreamVolume(AudioManager.STREAM_MUSIC, steps, AudioManager.FLAG_SHOW_UI)
        }
        audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / most
    }

    override suspend fun vibrate() = reporting { Vibration.start(context) }

    override suspend fun composeMessage(recipients: List<String>, text: String) = open(
        Intent(Intent.ACTION_SENDTO, Uri.fromParts("smsto", recipients.joinToString(";"), null))
            .putExtra("sms_body", text),
    )

    override suspend fun dial(number: String) = open(Intent(Intent.ACTION_DIAL, Uri.fromParts("tel", number, null)))

    override suspend fun setTorch(on: Boolean) = reporting { torch.set(on) }

    // endregion

    private suspend fun request(key: String, wanted: Array<String>): DevicePermission {
        val current = permissions.state(*wanted)
        if (current == DevicePermission.UNSUPPORTED || current == DevicePermission.GRANTED) return current
        // Only an answer counts, not leaving the app.
        val answer = calls.start(key, RequestMultiplePermissions(), wanted)
        if (!answer.isNullOrEmpty()) permissions.rememberAsked(wanted.first())
        return permissions.state(*wanted)
    }

    /** From the background Android drops the request without a word, so we have to say it. */
    private fun open(intent: Intent) {
        if (!ui.isForeground) throw Failures.background("The app is not on screen")
        try {
            context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (error: ActivityNotFoundException) {
            throw Failures.unsupported(error.message ?: "No app can do this")
        } catch (error: SecurityException) {
            throw Failures.unsupported(error.message ?: "The app does not let us")
        }
    }
}
