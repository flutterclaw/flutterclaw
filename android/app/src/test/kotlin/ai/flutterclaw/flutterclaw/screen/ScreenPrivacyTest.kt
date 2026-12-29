package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.ScreenKey
import android.accessibilityservice.AccessibilityService
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ResolveInfo
import android.content.pm.ServiceInfo
import android.os.Bundle
import android.view.accessibility.AccessibilityWindowInfo
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** What an agent never sees and never touches, whatever it asks for. */
class ScreenPrivacyTest : ScreenTest() {
    @Test
    fun `passwords stay on the phone`() {
        val password = node(text = "hunter2", children = emptyArray()) {
            isEditable = true
            isPassword = true
            hintText = "Password"
        }
        val visible = node(text = "hunter2") {
            isEditable = true
            inputType = android.text.InputType.TYPE_CLASS_TEXT or
                android.text.InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
        }
        show(node(children = arrayOf(password, visible)))
        showBar()
        val elements = run { snapshot(10, false) }.elements
        assertEquals(listOf(true, true), elements.map { it.isPassword })
        assertTrue(elements.none { it.text != null })
        assertEquals("Password", elements.first().hint)
        assertEquals("protected", failure { setText(0, "x", false, MAIL) })
    }

    @Test
    @Suppress("DEPRECATION")
    fun `protected apps are neither seen nor touched`() {
        val vault = Intent("android.service.autofill.AutofillService").setPackage("org.vault")
        shadowOf(application.packageManager).addResolveInfoForIntent(
            vault,
            ResolveInfo().apply { serviceInfo = ServiceInfo().apply { packageName = "org.vault"; name = "S" } },
        )
        showBar()
        val apps = listOf(
            application.packageName, "com.google.android.permissioncontroller", "org.vault", "com.android.vending",
        )
        for (app in apps) {
            show(node(app, "Allow", change = { isClickable = true }))
            assertEquals("protected", failure { snapshot(10, false) }, app)
            assertEquals("protected", failure { touch(at(10, 10), app) }, app)
            assertEquals("protected", failure { screenshot(500, 80, emptyList()) }, app)
            assertEquals("protected", failure { openApp(app) }, app)
        }
        assertTrue(shadowOf(service).gesturesDispatched.isEmpty())
        // The way out is open.
        run { press(ScreenKey.HOME, null) }
        assertEquals(listOf(AccessibilityService.GLOBAL_ACTION_HOME), shadowOf(service).globalActionsPerformed)
    }

    @Test
    fun `an agent cannot answer for the user in the notifications`() {
        val notifications = application.getSystemService(NotificationManager::class.java)
        showBar()
        show(node(SYSTEM_UI, "Allow", change = { isClickable = true }), AccessibilityWindowInfo.TYPE_SYSTEM)
        val allow = run { snapshot(10, false) }.elements.single().id
        run { tapElement(allow, false, SYSTEM_UI) }

        val press = PendingIntent.getBroadcast(application, 0, Intent("press"), PendingIntent.FLAG_IMMUTABLE)
        val question = Notification.Builder(application, "fc.approvals")
            .setSmallIcon(android.R.drawable.ic_menu_help)
            .addAction(Notification.Action.Builder(null, "Allow", press).build())
            .addExtras(Bundle().apply { putBoolean("ai.flutterclaw.fc_native.asks", true) })
            .build()
        notifications.notify(1, question)
        assertEquals("protected", failure { tapElement(allow, false, SYSTEM_UI) })
        assertEquals("protected", failure { touch(at(10, 10), SYSTEM_UI) })
        assertEquals("protected", failure { touch(way(10, 10, 10, 50, 100), SYSTEM_UI) })
        assertEquals("protected", failure { setText(allow, "yes", false, SYSTEM_UI) })
        assertEquals("protected", failure { press(ScreenKey.ENTER, SYSTEM_UI) })
        // Looking does no harm, and the status bar is on every picture.
        assertEquals(1, run { snapshot(10, false) }.elements.size)

        notifications.cancel(1)
        run { tapElement(allow, false, SYSTEM_UI) }
    }

    @Test
    fun `pages of the system that ask or give rights are protected`() {
        showBar()
        // Recording the screen is allowed in an activity of the system.
        show(node(SYSTEM_UI, "Start now"))
        assertEquals("protected", failure { snapshot(10, false) })
        for (app in listOf("com.miui.securitycenter", "com.oneplus.settings")) {
            show(node(app, children = arrayOf(node(app, "Display"))))
            assertEquals("protected", failure { snapshot(10, false) }, app)
            assertEquals("protected", failure { touch(at(10, 10), app) }, app)
        }
    }

    private fun page(title: String?, vararg rows: String) {
        val bar = node(SETTINGS, title) { viewIdResourceName = "$SETTINGS:id/collapsing_toolbar" }
        val list = rows.map { node(SETTINGS, it) { viewIdResourceName = "android:id/title" } }
        show(node(SETTINGS, children = arrayOf(bar, *list.toTypedArray())))
    }

    @Test
    @Config(sdk = [26, 36])
    fun `the settings are usable except for pages that give rights`() {
        showBar(SETTINGS)
        page("Töne", "Bedienungshilfen", "Klingelton")
        assertEquals(3, run { snapshot(10, false) }.elements.size)
        begin { touch(at(50, 300), SETTINGS) }
        assertEquals(1, shadowOf(service).gesturesDispatched.size)
        finish()

        val guarded = listOf(
            "Bedienungshilfen", "Bedienungs\u00ADhilfen", "Spezieller  App-Zugriff", "Developer options", "VPN", null,
        )
        for (title in guarded) {
            page(title, "Ein")
            assertEquals("protected", failure { snapshot(10, false) }, title)
            assertEquals("protected", failure { touch(at(50, 300), SETTINGS) }, title)
            assertEquals("protected", failure { screenshot(500, 80, emptyList()) }, title)
        }
        // Wherever this app stands, its own rights can be changed.
        page("Apps", "Uhr", application.applicationInfo.loadLabel(application.packageManager).toString())
        assertEquals("protected", failure { snapshot(10, false) })
        assertEquals("protected", failure { touch(at(50, 300), SETTINGS) })
    }

    @Test
    fun `settings whose pages have no names that are known are protected`() {
        titles = mapOf("accessibility_settings" to "Accessibility")
        showBar(SETTINGS)
        page("Sound", "Volume")
        assertEquals("protected", failure { snapshot(10, false) })
        assertEquals("protected", failure { openApp(SETTINGS) })
    }

    @Test
    fun `the list of apps says what an agent could do with each`() {
        val launcher = IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) }
        fun opens(scheme: String, host: String) = IntentFilter(Intent.ACTION_VIEW).apply {
            addCategory(Intent.CATEGORY_BROWSABLE)
            addDataScheme(scheme)
            addDataAuthority(host, null)
        }
        val filters = mapOf(
            MAIL to emptyList(),
            "com.my.bank" to emptyList(),
            "com.net" to listOf(opens("https", "example.com")),
            "com.other.telegram" to listOf(opens("tg", "resolve")),
        )
        for ((app, more) in filters) {
            val main = ComponentName(app, "$app.Main")
            shadowOf(application.packageManager).run {
                addActivityIfNotPresent(main)
                (more + launcher).forEach { addIntentFilterForActivity(main, it) }
            }
        }
        val apps = run { apps(isAll = false) }.associateBy { it.packageName }
        val ours = application.packageName
        assertEquals(filters.keys + ours, apps.keys)
        assertEquals(setOf("com.my.bank", ours), apps.filterValues { it.isProtected }.keys)
        assertEquals(setOf("com.net"), apps.filterValues { it.isBrowser }.keys)
        assertEquals(setOf("com.other.telegram"), apps.filterValues { it.isMessenger }.keys)
    }
}
