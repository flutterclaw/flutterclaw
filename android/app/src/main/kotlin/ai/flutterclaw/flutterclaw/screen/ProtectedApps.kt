package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenCare
import ai.flutterclaw.fc_native.notices.OpenQuestions
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import java.util.concurrent.ConcurrentHashMap

/**
 * Says whose a window is, and what its user has to know about that app.
 *
 * Two things are for no agent, whatever it was allowed: this app, where the user approves what
 * agents want, with every page of the system on which its own rights stand, and the lock of the
 * phone. For everything with a [ScreenCare] the user decides by name; this is the one place that
 * knows these apps.
 */
internal class ProtectedApps(
    private val context: Context,
    private val settings: SettingsGuard = SettingsGuard(context),
) {
    private val packages = context.packageManager

    /** Asking the system takes some milliseconds, and a screen has the same app for a while. */
    private val known = ConcurrentHashMap<String, Care>()

    private class Care(val of: ScreenCare?)

    /**
     * The name under which the user allows what [root] shows. Pages of the settings that give
     * rights, and questions of the system, have one of their own: whoever allows an agent to change
     * the sound has not allowed it these. Throws for what is for no agent.
     */
    fun nameOf(root: AccessibilityNodeInfo): String {
        val app = root.packageName?.toString() ?: throw NativeError("failed", "The screen does not say whose it is")
        check(app)
        return when {
            app == SETTINGS -> when (settings.kindOf(root)) {
                SettingsGuard.Page.FREE -> SETTINGS
                SettingsGuard.Page.RIGHTS -> if (settings.areKnown) SETTINGS_RIGHTS else SETTINGS
                SettingsGuard.Page.NEVER -> throw refusal("this page of the settings")
            }
            // Recording the screen, debugging and paying are asked in activities. The bars and the
            // notifications are no activities.
            app == SYSTEM_UI && root.window?.type != AccessibilityWindowInfo.TYPE_SYSTEM ->
                SYSTEM_QUESTIONS.also { refuseOurs(root) }
            else -> {
                if (careOf(app).let { it == ScreenCare.RIGHTS || it == ScreenCare.INSTALLS }) refuseOurs(root)
                app
            }
        }
    }

    /** The same for a touch. An agent must not answer in the notifications what the user is asked there. */
    fun nameToTouch(root: AccessibilityNodeInfo): String {
        val name = nameOf(root)
        if (name == SYSTEM_UI && OpenQuestions.areShown(context)) {
            throw refusal("the notifications before the user has answered or removed those of this app")
        }
        return name
    }

    /** Null for what is for no agent. */
    fun nameOrNull(root: AccessibilityNodeInfo): String? = try {
        nameOf(root)
    } catch (_: NativeError) {
        null
    }

    /** Wherever this app is named, its own rights can be changed. */
    private fun refuseOurs(root: AccessibilityNodeInfo) {
        if (settings.namesUs(root)) throw refusal("a page about this app")
    }

    fun check(packageName: String) {
        if (isProtected(packageName)) throw refusal(packageName)
    }

    fun isProtected(packageName: String) = packageName == context.packageName || packageName == LOCK

    /** What the user has to know about [name], which can be one of [nameOf]. Null for an app like any other. */
    fun careOf(name: String): ScreenCare? = when (name) {
        SETTINGS_RIGHTS, SYSTEM_QUESTIONS -> ScreenCare.RIGHTS
        SETTINGS -> if (settings.areKnown) null else ScreenCare.RIGHTS
        else -> known.getOrPut(name) { Care(find(name)) }.of
    }

    private fun find(app: String): ScreenCare? = NAMED.entries.firstOrNull { app in it.value }?.key
        ?: app.split('.').firstNotNullOfOrNull(WORDS::get)
        ?: when {
            shows(app, Intent(ASK_FOR_PERMISSIONS)) -> ScreenCare.RIGHTS
            offers(app, HOST_CARD) -> ScreenCare.MONEY
            // Browsers fill in passwords too, and are more than that.
            PASSWORDS.any { offers(app, it) } && !isBrowser(app) -> ScreenCare.SECRETS
            else -> null
        }

    private fun offers(packageName: String, service: String) =
        packages.queryIntentServices(Intent(service).setPackage(packageName), 0).isNotEmpty()

    private fun shows(packageName: String, page: Intent) =
        packages.queryIntentActivities(page.setPackage(packageName), 0).isNotEmpty()

    private fun isBrowser(packageName: String) = shows(
        packageName,
        Intent(Intent.ACTION_VIEW, Uri.parse("https://example.com")).addCategory(Intent.CATEGORY_BROWSABLE),
    )

    private fun refusal(what: String) = NativeError("protected", "Agents cannot use $what")

    companion object {
        const val SYSTEM_UI = "com.android.systemui"

        /** Usable like any app except for some of its pages. See [SettingsGuard]. */
        const val SETTINGS = "com.android.settings"

        /** These pages. `screen_shade.dart` in fc_phone has the same names. */
        const val SETTINGS_RIGHTS = "$SETTINGS#rights"

        /** What the system asks in a window of its own, such as whether to record the screen. */
        const val SYSTEM_QUESTIONS = "$SYSTEM_UI#questions"

        private const val LOCK = "com.android.keyguard"

        /** The app a name of [nameOf] belongs to. */
        fun appOf(name: String) = name.substringBefore('#')

        /** `PackageManager.ACTION_REQUEST_PERMISSIONS`, which is not public. */
        private const val ASK_FOR_PERMISSIONS = "android.content.pm.action.REQUEST_PERMISSIONS"
        private const val HOST_CARD = "android.nfc.cardemulation.action.HOST_APDU_SERVICE"
        private val PASSWORDS = listOf(
            "android.service.autofill.AutofillService",
            "android.service.credentials.CredentialProviderService",
        )

        /**
         * Parts of a package name that say enough. What phone makers add to the settings gives apps
         * their rights too, and nothing tells its pages apart.
         */
        private val WORDS = mapOf(
            "settings" to ScreenCare.RIGHTS,
            "securitycenter" to ScreenCare.RIGHTS,
            "safecenter" to ScreenCare.RIGHTS,
            "systemmanager" to ScreenCare.RIGHTS,
            "permissionmanager" to ScreenCare.RIGHTS,
            "mobilemanager" to ScreenCare.RIGHTS,
            "permissioncontroller" to ScreenCare.RIGHTS,
            "packageinstaller" to ScreenCare.INSTALLS,
            "credentialmanager" to ScreenCare.SECRETS,
            "authenticator" to ScreenCare.SECRETS,
            "authenticator2" to ScreenCare.SECRETS,
            "wallet" to ScreenCare.MONEY,
            "bank" to ScreenCare.MONEY,
            "banking" to ScreenCare.MONEY,
        )

        /** What the rules above do not find, or would find something else about. */
        private val NAMED = mapOf(
            ScreenCare.RIGHTS to setOf(
                "com.android.certinstaller",
                "com.android.managedprovisioning",
                "com.android.vpndialogs",
                "com.google.android.gms",
                "com.iqoo.secure",
                "com.oplus.battery",
                "com.samsung.android.lool",
                "com.samsung.android.sm",
                "com.topjohnwu.magisk",
                "io.github.vvb2060.magisk",
                "me.bmax.apatch",
                "me.weishu.kernelsu",
                "moe.shizuku.privileged.api",
            ),
            ScreenCare.INSTALLS to setOf(
                "com.amazon.venezia",
                "com.android.vending",
                "com.aurora.store",
                "com.heytap.market",
                "com.huawei.appmarket",
                "com.sec.android.app.samsungapps",
                "com.xiaomi.mipicks",
                "org.fdroid.fdroid",
            ),
            ScreenCare.SECRETS to setOf(
                "com.agilebits.onepassword",
                "com.authy.authy",
                "com.beemdevelopment.aegis",
                "com.callpod.android_apps.keeper",
                "com.dashlane",
                "com.duosecurity.duomobile",
                "com.lastpass.lpandroid",
                "com.onepassword.android",
                "com.samsung.android.samsungpass",
                "com.samsung.android.samsungpassautofill",
                "com.x8bit.bitwarden",
                "keepass2android.keepass2android",
                "org.keepassdroid",
                "proton.android.pass",
            ),
            ScreenCare.MONEY to setOf(
                "com.google.android.apps.nbu.paisa.user",
                "com.google.android.apps.walletnfcrel",
                "com.paypal.android.p2pmobile",
                "com.revolut.revolut",
                "com.samsung.android.spay",
                "com.samsung.android.spaymini",
                "com.squareup.cash",
                "com.transferwise.android",
                "com.venmo",
            ),
            ScreenCare.COMMANDS to setOf("com.android.shell", "com.termux"),
        )
    }
}
