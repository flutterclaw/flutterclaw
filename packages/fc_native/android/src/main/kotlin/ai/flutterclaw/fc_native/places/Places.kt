package ai.flutterclaw.fc_native.places

import ai.flutterclaw.fc_native.FcNative
import ai.flutterclaw.fc_native.NativeCrossing
import ai.flutterclaw.fc_native.NativePlace
import ai.flutterclaw.fc_native.NativePlaceAccess
import ai.flutterclaw.fc_native.PlacesHostApi
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.core.Permissions
import ai.flutterclaw.fc_native.core.Settings
import ai.flutterclaw.fc_native.core.reporting
import ai.flutterclaw.fc_native.engine.ActivityCalls
import android.Manifest.permission.ACCESS_BACKGROUND_LOCATION
import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.location.LocationManager
import android.os.Build
import android.util.Log
import androidx.activity.result.contract.ActivityResultContracts.RequestMultiplePermissions
import androidx.core.content.edit
import java.util.UUID
import kotlinx.coroutines.flow.Flow
import org.json.JSONArray
import org.json.JSONObject

/**
 * Tells when the phone enters or leaves a place, with what Android itself offers: the services of
 * Google Play are not on every phone.
 *
 * The system watches while the app is closed, and starts it for a crossing. It forgets everything
 * when the phone restarts, so the places are stored. It also reports a phone that has been inside
 * all along, so what was known last is stored too, and only a change of it counts. Main thread only.
 */
internal class Places(
    private val settings: Settings,
    private val permissions: Permissions,
    private val calls: ActivityCalls,
    private val fences: Fences,
    private val now: () -> Long = System::currentTimeMillis,
) : PlacesHostApi {
    private val outbox: EventOutbox<NativeCrossing> =
        EventOutbox(stateOf = { it.receipt }, onListener = ::giveWaiting)

    /** The system has the places since this process runs. */
    private var isArmed = false

    override fun crossings(): Flow<NativeCrossing> = outbox.events

    // region Access

    /** Before Android 10 an app that is closed needs no permission of its own. */
    private val needed =
        if (Build.VERSION.SDK_INT >= 29) listOf(ACCESS_FINE_LOCATION, ACCESS_BACKGROUND_LOCATION)
        else listOf(ACCESS_FINE_LOCATION)

    override fun access(): NativePlaceAccess {
        // Never granted when the manifest does not have it, on any version of Android.
        if (!permissions.isDeclared(ACCESS_BACKGROUND_LOCATION) || !fences.areSupported) {
            return NativePlaceAccess.UNSUPPORTED
        }
        val missing = needed.firstOrNull { !permissions.isGranted(it) }
        return when {
            missing == null -> NativePlaceAccess.GRANTED.also { arm() }
            permissions.wasAsked(missing) -> NativePlaceAccess.DENIED
            else -> NativePlaceAccess.NOT_DETERMINED
        }
    }

    /** One after the other: Android refuses a question about both. The second opens its settings. */
    override suspend fun requestAccess(): NativePlaceAccess {
        if (access() == NativePlaceAccess.UNSUPPORTED) return NativePlaceAccess.UNSUPPORTED
        for (permission in needed) {
            if (permissions.isGranted(permission)) continue
            val wanted = if (permission == ACCESS_FINE_LOCATION) {
                arrayOf(ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION)
            } else {
                arrayOf(permission)
            }
            // Only an answer counts, not leaving the app.
            val answer = calls.start("places", RequestMultiplePermissions(), wanted)
            if (!answer.isNullOrEmpty()) permissions.rememberAsked(permission)
            if (!permissions.isGranted(permission)) break
        }
        return access()
    }

    // endregion
    // region Watching

    override fun watch(places: List<NativePlace>) = reporting {
        val before = watched().associateBy { it.id }
        val after = places.map { place ->
            val known = before[place.id]
            if (known != null && known.isSameCircleAs(place)) known else Watched.of(place)
        }
        for (gone in before.keys - after.map { it.id }.toSet()) fences.remove(gone)
        remember(after)
        if (after != before.values.toList()) isArmed = false
        access()
        Unit
    }

    /** Hands the places to the system, once for each process and after a restart of the phone. */
    fun arm() {
        if (isArmed || needed.any { !permissions.isGranted(it) }) return
        isArmed = true
        for (place in watched()) {
            val isInside = fences.isInside(place)
            if (place.isInside == null) {
                // Nothing crossed: this is where it all begins.
                val since = if (place.sinceMillis == 0L) now() else place.sinceMillis
                change(place.copy(isInside = isInside, sinceMillis = since))
            } else if (isInside != null) {
                // The phone moved while it was off, or before the app was updated.
                crossed(place.id, isInside)
            }
            try {
                fences.set(place)
            } catch (error: SecurityException) {
                // The user takes the permission back at this moment.
                Log.w(TAG, "A place is not watched", error)
                isArmed = false
                return
            }
        }
    }

    /** The system reports where the phone is. Returns whether that is news. */
    fun crossed(id: String, isInside: Boolean): Boolean {
        // It can be on its way while the routine is deleted.
        val place = watched().firstOrNull { it.id == id } ?: return false
        if (place.isInside == isInside) return false
        change(place.copy(isInside = isInside))
        val isFirstLook = place.isInside == null && isInside && now() - place.sinceMillis < FIRST_LOOK_MILLIS
        if (isFirstLook) return false
        report(NativeCrossing(UUID.randomUUID().toString(), id, isInside, now()))
        return true
    }

    private fun change(place: Watched) = remember(watched().map { if (it.id == place.id) place else it })

    private fun watched(): List<Watched> = read(WATCHED).map(Watched::from)

    private fun remember(places: List<Watched>) = write(WATCHED, places.map(Watched::toJson))

    // endregion
    // region On the way to Dart

    private fun report(crossing: NativeCrossing) {
        val record = JSONObject()
            .put("receipt", crossing.receipt)
            .put("place", crossing.placeId)
            .put("inside", crossing.isInside)
            .put("at", crossing.atMillis)
            .put(HANDED, if (outbox.isListening) 1 else 0)
        write(WAITING, (read(WAITING) + record).takeLast(CAPACITY))
        if (outbox.isListening) outbox.send(crossing)
    }

    override fun confirm(receipt: String) =
        write(WAITING, read(WAITING).filterNot { it.getString("receipt") == receipt })

    private fun giveWaiting() {
        // What cannot be finished may be what ends the app each time.
        val given = read(WAITING).filter { it.getInt(HANDED) < MOST_HANDED }
        write(WAITING, given.onEach { it.put(HANDED, it.getInt(HANDED) + 1) })
        for (record in given) {
            outbox.send(
                NativeCrossing(
                    record.getString("receipt"),
                    record.getString("place"),
                    record.getBoolean("inside"),
                    record.getLong("at"),
                ),
            )
        }
    }

    // endregion

    private fun read(key: String): List<JSONObject> {
        val all = JSONArray(settings.preferences.getString(key, null) ?: "[]")
        return List(all.length(), all::getJSONObject)
    }

    /** At once: the system may end the process as soon as the crossing was heard. */
    private fun write(key: String, records: List<JSONObject>) = settings.preferences.edit(commit = true) {
        if (records.isEmpty()) remove(key) else putString(key, JSONArray(records).toString())
    }

    private companion object {
        const val TAG = "Places"
        const val WATCHED = "places.watched"
        const val WAITING = "places.waiting"
        const val HANDED = "handed"
        const val CAPACITY = 100
        const val MOST_HANDED = 3

        /** Until then a phone that is found inside was there when it all began. */
        const val FIRST_LOOK_MILLIS = 10 * 60_000L
    }
}

/** The border of a place was crossed, or the system found out where the phone is. */
internal class PlaceReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.data?.schemeSpecificPart ?: return
        if (!intent.hasExtra(LocationManager.KEY_PROXIMITY_ENTERING)) return
        val native = FcNative.of(context)
        val isInside = intent.getBooleanExtra(LocationManager.KEY_PROXIMITY_ENTERING, false)
        if (native.places.crossed(id, isInside)) native.runDart(goAsync())
    }
}
