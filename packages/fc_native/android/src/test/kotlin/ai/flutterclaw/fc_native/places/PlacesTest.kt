package ai.flutterclaw.fc_native.places

import ai.flutterclaw.fc_native.NativePlace
import ai.flutterclaw.fc_native.NativePlaceAccess
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.core.Permissions
import ai.flutterclaw.fc_native.core.Settings
import ai.flutterclaw.fc_native.engine.ActivityCalls
import android.Manifest.permission.ACCESS_BACKGROUND_LOCATION
import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.content.Intent
import android.location.Location
import android.location.LocationManager
import android.net.Uri
import android.os.SystemClock
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.junit.Before
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@Config(sdk = [36])
class PlacesTest : PhoneTest() {
    private val settings = Settings(application)
    private val system = FakeFences()
    private var now = 1_000_000L
    private val home = NativePlace("home", 40.4, -3.7, 200.0)
    private val work = NativePlace("work", 40.5, -3.6, 200.0)

    /** As a new process has them. */
    private fun places() =
        Places(settings, Permissions(application, settings), ActivityCalls(native.ui), system) { now }

    @Before
    fun installFullEdition() = declare(ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION, ACCESS_BACKGROUND_LOCATION)

    private fun declare(vararg permissions: String) {
        shadowOf(application.packageManager).getInternalMutablePackageInfo(application.packageName)
            .requestedPermissions = arrayOf(*permissions)
    }

    private fun allow() = shadow.grantPermissions(ACCESS_FINE_LOCATION, ACCESS_BACKGROUND_LOCATION)

    @Test
    fun `an edition that does not declare it cannot watch places`() {
        declare(ACCESS_FINE_LOCATION)
        assertEquals(NativePlaceAccess.UNSUPPORTED, places().access())
    }

    @Test
    fun `knowing the place only while the app is open is not enough`() {
        val places = places()
        assertEquals(NativePlaceAccess.NOT_DETERMINED, places.access())
        shadow.grantPermissions(ACCESS_FINE_LOCATION)
        assertEquals(NativePlaceAccess.NOT_DETERMINED, places.access())
        Permissions(application, settings).rememberAsked(ACCESS_BACKGROUND_LOCATION)
        assertEquals(NativePlaceAccess.DENIED, places.access())
        shadow.grantPermissions(ACCESS_BACKGROUND_LOCATION)
        assertEquals(NativePlaceAccess.GRANTED, places.access())
    }

    @Test
    fun `places wait for the permission`() {
        val places = places()
        places.watch(listOf(home))
        assertEquals(emptySet(), system.watched)
        allow()
        places.access()
        assertEquals(setOf("home"), system.watched)
    }

    @Test
    fun `the system watches what is wanted and nothing else`() {
        allow()
        val places = places()
        places.watch(listOf(home, work))
        assertEquals(setOf("home", "work"), system.watched)
        places.watch(listOf(work))
        assertEquals(setOf("work"), system.watched)
        assertFalse(places.crossed("home", true))
    }

    @Test
    fun `a restart gives the places to the system again`() {
        allow()
        places().watch(listOf(home))
        system.watched.clear()
        places().arm()
        assertEquals(setOf("home"), system.watched)
    }

    @Test
    fun `where the phone already was is no crossing`() {
        allow()
        val places = places()
        places.watch(listOf(home))
        // The system tells it as soon as it knows.
        now += 60_000
        assertFalse(places.crossed("home", true))
        assertTrue(places.crossed("home", false))
        assertTrue(places.crossed("home", true))
        // And again after each restart.
        assertFalse(places().also { it.arm() }.crossed("home", true))
    }

    @Test
    fun `who begins outside arrives at once`() {
        allow()
        system.inside = false
        val places = places()
        places.watch(listOf(home))
        assertTrue(places.crossed("home", true))
    }

    @Test
    fun `who begins somewhere unknown arrives later`() {
        allow()
        val places = places()
        places.watch(listOf(home))
        now += 11 * 60_000
        assertTrue(places.crossed("home", true))
    }

    @Test
    fun `a move while the phone was off is noticed`() {
        allow()
        system.inside = true
        places().watch(listOf(home))
        system.inside = false
        val after = places()
        after.arm()
        val heard = listen(after.crossings()).heard
        assertEquals(listOf("home" to false), heard.map { it.placeId to it.isInside })
    }

    @Test
    fun `another circle begins anew`() {
        allow()
        system.inside = true
        val places = places()
        places.watch(listOf(home))
        system.inside = null
        places.watch(listOf(home.copy(radius = 500.0)))
        assertFalse(places.crossed("home", true))
    }

    @Test
    fun `a crossing is told until it is confirmed, but not for ever`() {
        allow()
        system.inside = false
        places().also { it.watch(listOf(home)) }.crossed("home", true)
        fun told() = listen(places().crossings()).also { it.job.cancel() }.heard
        val first = told().single()
        assertEquals(1_000_000L, first.atMillis)
        assertEquals(first, told().single())
        places().confirm(first.receipt)
        assertEquals(emptyList(), told())

        places().crossed("home", false)
        repeat(3) { assertEquals(1, told().size) }
        assertEquals(emptyList(), told())
    }

    @Test
    fun `a crossing starts Dart, and a place that is gone does not`() {
        native.places.watch(listOf(home))
        fun report(id: String) {
            val intent = Intent(application, PlaceReceiver::class.java)
                .setData(Uri.fromParts("place", id, null))
                .putExtra(LocationManager.KEY_PROXIMITY_ENTERING, true)
            PlaceReceiver().onReceive(application, intent)
            settle()
        }
        report("gone")
        assertEquals(0, startedEngines)
        report("home")
        assertEquals(1, startedEngines)
    }

    @Test
    fun `the last known position counts only when it is clear`() {
        val manager = shadowOf(application.getSystemService(LocationManager::class.java))
        shadow.grantPermissions(ACCESS_FINE_LOCATION)
        manager.setProviderEnabled(LocationManager.GPS_PROVIDER, true)
        val fences = SystemFences(application)
        fun at(latitude: Double, accuracy: Float) = manager.setLastKnownLocation(
            LocationManager.GPS_PROVIDER,
            Location(LocationManager.GPS_PROVIDER).also {
                it.latitude = latitude
                it.longitude = -3.7
                it.accuracy = accuracy
                it.elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
            },
        )
        val place = Watched.of(home)
        assertEquals(null, fences.isInside(place))
        at(40.4, accuracy = 20f)
        assertEquals(true, fences.isInside(place))
        at(40.5, accuracy = 20f)
        assertEquals(false, fences.isInside(place))
        at(40.4, accuracy = 900f)
        assertEquals(null, fences.isInside(place))
    }

    private class FakeFences : Fences {
        val watched = mutableSetOf<String>()

        /** Where the phone is, as far as the system knows. */
        var inside: Boolean? = null

        override val areSupported = true

        override fun set(place: Watched) {
            watched += place.id
        }

        override fun remove(id: String) {
            watched -= id
        }

        override fun isInside(place: Watched) = inside
    }
}
