package ai.flutterclaw.fc_native.apps

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.PageIntent
import ai.flutterclaw.fc_native.PhoneTest
import android.app.KeyguardManager
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ActivityInfo
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.net.Uri
import android.util.Xml
import java.io.StringReader
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Test
import org.robolectric.Shadows.shadowOf

/** Pages of other apps, started with data. */
class AppIntentsTest : PhoneTest() {
    private var isOnScreen = true
    private val intents = AppIntents(application, { isOnScreen }, Dispatchers.Unconfined)
    private val packages get() = shadowOf(application.packageManager)

    private fun wanted(
        action: String? = null,
        address: String? = "geo:0,0?q=cafe",
        type: String? = null,
        app: String? = null,
        page: String? = null,
        extras: Map<String, Any> = emptyMap(),
    ) = PageIntent(action, address, type, app, page, extras)

    private fun code(action: suspend AppIntents.() -> Unit) =
        assertFailsWith<NativeError> { runBlocking { intents.action() } }.code

    /** A page that shows `geo:` addresses. */
    private fun install(app: String, isExported: Boolean = true): ComponentName {
        val page = ComponentName(app, "$app.Map")
        packages.installPackage(
            PackageInfo().apply {
                packageName = app
                applicationInfo = ApplicationInfo().apply {
                    packageName = app
                    name = app
                }
                activities = arrayOf(
                    ActivityInfo().apply {
                        packageName = app
                        name = page.className
                        exported = isExported
                        applicationInfo = this@AppIntentsTest.application.applicationInfo.let { ApplicationInfo(it) }
                            .apply { packageName = app }
                    },
                )
            },
        )
        packages.addIntentFilterForActivity(
            page,
            IntentFilter(Intent.ACTION_VIEW).apply {
                addCategory(Intent.CATEGORY_DEFAULT)
                addDataScheme("geo")
            },
        )
        return page
    }

    @Test
    fun `starts the page that was found, with its data`() = runBlocking {
        val page = install("com.trails")
        val intent = wanted(extras = mapOf("a" to "x", "b" to 3, "c" to 5_000_000_000, "d" to true, "e" to listOf("1", "2")))
        val target = intents.resolve(intent)
        assertEquals("com.trails" to false, target.packageName to target.isChoice)
        intents.start(intent, "com.trails")

        val started = shadowOf(application).nextStartedActivity
        assertEquals(page, started.component)
        assertEquals(Intent.ACTION_VIEW, started.action)
        assertEquals(Uri.parse("geo:0,0?q=cafe"), started.data)
        assertEquals("x", started.getStringExtra("a"))
        assertEquals(3, started.getIntExtra("b", 0))
        assertEquals(5_000_000_000, started.getLongExtra("c", 0))
        assertTrue(started.getBooleanExtra("d", false))
        assertEquals(listOf("1", "2"), started.getStringArrayExtra("e")?.toList())
        // The other app may read nothing of this one.
        val lending = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        assertEquals(0, started.flags and lending)
    }

    @Test
    fun `starts a page by its name`() = runBlocking {
        val page = install("com.trails")
        val intent = wanted(action = Intent.ACTION_MAIN, address = null, app = "com.trails", page = ".Map")
        assertEquals("com.trails", intents.resolve(intent).packageName)
        intents.start(intent, "com.trails")
        assertEquals(page, shadowOf(application).nextStartedActivity.component)
    }

    @Test
    fun `starts no other app than the one that was agreed on`() {
        install("com.trails")
        assertEquals("notFound", code { start(wanted(), "com.maps") })
        assertEquals("notFound", code { resolve(wanted(address = "other:1")) })
        assertNull(shadowOf(application).nextStartedActivity)
    }

    @Test
    fun `never starts this app, nor a page that is not for others`() {
        install(application.packageName)
        assertEquals("protected", code { resolve(wanted()) })
        assertEquals("protected", code { start(wanted(app = application.packageName), application.packageName) })
        assertEquals("protected", code { pages(application.packageName) })
        install("com.trails", isExported = false)
        assertEquals("notFound", code { resolve(wanted(app = "com.trails", page = "com.trails.Map")) })
        assertNull(shadowOf(application).nextStartedActivity)
    }

    @Test
    fun `lets the user choose, but not this app`() = runBlocking {
        val chooser = ResolveInfo().apply {
            activityInfo = ActivityInfo().apply {
                packageName = "android"
                name = "com.android.internal.app.ResolverActivity"
                exported = true
                applicationInfo = ApplicationInfo().apply { packageName = "android" }
            }
        }
        val share = Intent(Intent.ACTION_SEND).setType("text/plain")
        @Suppress("DEPRECATION")
        packages.addResolveInfoForIntent(share, chooser)
        val intent = wanted(action = Intent.ACTION_SEND, address = null, type = "text/plain")
        assertTrue(intents.resolve(intent).isChoice)
        intents.start(intent, "android")

        val started = shadowOf(application).nextStartedActivity
        assertEquals(Intent.ACTION_CHOOSER, started.action)
        assertNull(started.component)
        assertTrue(started.hasExtra(Intent.EXTRA_EXCLUDE_COMPONENTS))
    }

    @Test
    fun `starts nothing from behind or above the lock`() {
        install("com.trails")
        isOnScreen = false
        assertEquals("background", code { start(wanted(), "com.trails") })
        shadowOf(application.getSystemService(KeyguardManager::class.java)).setKeyguardLocked(true)
        assertEquals("locked", code { start(wanted(), "com.trails") })
        assertNull(shadowOf(application).nextStartedActivity)
    }

    @Test
    fun `lists the pages for others`() = runBlocking {
        install("com.trails")
        install("com.hidden", isExported = false)
        assertEquals(listOf("com.trails.Map"), intents.pages("com.trails").map { it.name })
        assertEquals(emptyList(), intents.pages("com.hidden"))
        assertEquals("notFound", code { pages("com.gone") })
    }

    @Test
    fun `reads what a manifest says about pages`() {
        val android = "xmlns:android='http://schemas.android.com/apk/res/android'"
        fun read(text: String) = AppManifest.read(
            Xml.newPullParser().apply {
                setFeature(org.xmlpull.v1.XmlPullParser.FEATURE_PROCESS_NAMESPACES, true)
                setInput(StringReader(text))
            },
            "com.trails",
            { if (it == "@7f01") "trails.example" else it },
        )
        val pages = read(
            """
            <manifest $android package='com.trails'><application>
              <activity android:name='.Map'>
                <intent-filter>
                  <action android:name='android.intent.action.VIEW'/>
                  <data android:scheme='https' android:host='@7f01' android:pathPrefix='/way'/>
                  <data android:scheme='geo'/>
                </intent-filter>
                <intent-filter><action android:name='android.intent.action.SEND'/><data android:mimeType='text/plain'/></intent-filter>
              </activity>
              <service android:name='.Sync'><intent-filter><action android:name='a.SYNC'/></intent-filter></service>
              <activity-alias android:name='Old' android:targetActivity='.Map'/>
            </application></manifest>
            """.trim(),
        )
        assertEquals(setOf("com.trails.Map", "com.trails.Old"), pages.keys)
        val map = pages.getValue("com.trails.Map")
        assertEquals(listOf(Intent.ACTION_VIEW, Intent.ACTION_SEND), map.actions.toList())
        assertEquals(listOf("https://trails.example/way", "geo:"), map.addresses.toList())
        assertEquals(listOf("text/plain"), map.types.toList())
        assertEquals(emptyMap(), read("<manifest $android package='android'><application/></manifest>"))
    }
}
