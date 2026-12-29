package ai.flutterclaw.fc_native.places

import ai.flutterclaw.fc_native.NativePlace
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import java.util.concurrent.TimeUnit
import org.json.JSONObject

/** A place and what was last known about it. */
internal data class Watched(
    val id: String,
    val latitude: Double,
    val longitude: Double,
    val radius: Double,
    /** Null until the system told. */
    val isInside: Boolean? = null,
    /** When the system got the place for the first time. */
    val sinceMillis: Long = 0,
) {
    fun isSameCircleAs(place: NativePlace) =
        latitude == place.latitude && longitude == place.longitude && radius == place.radius

    fun toJson(): JSONObject = JSONObject()
        .put("id", id)
        .put("latitude", latitude)
        .put("longitude", longitude)
        .put("radius", radius)
        .putOpt("inside", isInside)
        .put("since", sinceMillis)

    companion object {
        fun of(place: NativePlace) = Watched(place.id, place.latitude, place.longitude, place.radius)

        fun from(json: JSONObject) = Watched(
            json.getString("id"),
            json.getDouble("latitude"),
            json.getDouble("longitude"),
            json.getDouble("radius"),
            if (json.has("inside")) json.getBoolean("inside") else null,
            json.getLong("since"),
        )
    }
}

/** What the system does with places. */
internal interface Fences {
    val areSupported: Boolean

    /** Replaces the one before with the same id. */
    fun set(place: Watched)

    fun remove(id: String)

    /** Null when the system does not know well enough where the phone is, which costs nothing to ask. */
    fun isInside(place: Watched): Boolean?
}

/** Every call needs the permission, which [Places] has checked. */
@SuppressLint("MissingPermission")
internal class SystemFences(private val context: Context) : Fences {
    private val locations: LocationManager? = context.getSystemService(LocationManager::class.java)

    override val areSupported
        get() = locations != null && context.packageManager.hasSystemFeature(PackageManager.FEATURE_LOCATION)

    override fun set(place: Watched) {
        val crossing = crossing(place.id)
        // Its circle may be another one now.
        locations?.removeProximityAlert(crossing)
        locations?.addProximityAlert(place.latitude, place.longitude, place.radius.toFloat(), NEVER_ENDS, crossing)
    }

    override fun remove(id: String) {
        val crossing = crossing(id)
        locations?.removeProximityAlert(crossing)
        crossing.cancel()
    }

    override fun isInside(place: Watched): Boolean? {
        val last = last() ?: return null
        val distance = FloatArray(1)
        Location.distanceBetween(last.latitude, last.longitude, place.latitude, place.longitude, distance)
        return when {
            distance[0] + last.accuracy < place.radius -> true
            distance[0] - last.accuracy > place.radius -> false
            else -> null
        }
    }

    /** What some app asked for in the last minutes. */
    private fun last(): Location? {
        val all = locations?.getProviders(true).orEmpty().mapNotNull { locations?.getLastKnownLocation(it) }
        val earliest = SystemClock.elapsedRealtimeNanos() - TimeUnit.MINUTES.toNanos(FRESH_MINUTES)
        return all.filter { it.elapsedRealtimeNanos > earliest && it.hasAccuracy() }.minByOrNull { it.accuracy }
    }

    /** Mutable, because the system adds the direction. It names our receiver, so nobody else gets it. */
    private fun crossing(id: String): PendingIntent {
        val intent = Intent(context, PlaceReceiver::class.java).setData(Uri.fromParts("place", id, null))
        val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        return PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or mutable)
    }

    private companion object {
        const val NEVER_ENDS = -1L
        const val FRESH_MINUTES = 5L
    }
}
