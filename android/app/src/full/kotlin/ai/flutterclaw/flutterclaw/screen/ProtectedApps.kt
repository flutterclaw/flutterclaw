package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.notices.OpenQuestions
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import java.util.concurrent.ConcurrentHashMap

/**
 * What no agent may see or touch, whatever it was told to do: our own app, where the user approves
 * what agents want, questions of the system about permissions, password managers, and money.
 */
internal class ProtectedApps(
    private val context: Context,
    private val settings: SettingsGuard = SettingsGuard(context),
) {
    private val packages = context.packageManager

    /** Asking the system takes some milliseconds, and a screen has the same app for a while. */
    private val known = ConcurrentHashMap<String, Boolean>()

    /** Throws when [root] belongs to a protected app or shows a protected page. */
    fun check(root: AccessibilityNodeInfo) {
        val app = root.packageName?.toString() ?: throw NativeError("failed", "The screen does not say whose it is")
        check(app)
        if (app == SETTINGS && settings.isGuarded(root)) throw refusal("this page of the settings")
        if (app == SYSTEM_UI) {
            // Recording the screen, debugging and paying are asked in activities. The bars and the
            // notifications are no activities.
            if (root.window?.type != AccessibilityWindowInfo.TYPE_SYSTEM) throw refusal("questions of the system")
        }
    }

    /** The same for a touch. An agent must not answer in the notifications what the user is asked there. */
    fun checkTouch(root: AccessibilityNodeInfo) {
        check(root)
        if (root.packageName?.toString() == SYSTEM_UI && OpenQuestions.areShown(context)) {
            throw refusal("the notifications before the user has answered or removed those of this app")
        }
    }

    fun check(packageName: String) {
        if (isProtected(packageName)) throw refusal(packageName)
    }

    /** The same without a reason, for what stands beside the app in front. */
    fun isProtected(root: AccessibilityNodeInfo): Boolean = try {
        check(root)
        false
    } catch (_: NativeError) {
        true
    }

    fun isProtected(packageName: String): Boolean = known.getOrPut(packageName) {
        packageName == context.packageName ||
            packageName in ALWAYS ||
            (if (packageName == SETTINGS) !settings.areKnown else packageName.split('.').any { it in WORDS }) ||
            shows(packageName, Intent(ASK_FOR_PERMISSIONS)) ||
            offers(packageName, HOST_CARD) ||
            // Browsers fill in passwords too, and are more than that.
            (PASSWORDS.any { offers(packageName, it) } && !isBrowser(packageName))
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

        /** Usable except for some of its pages. See [SettingsGuard]. */
        const val SETTINGS = "com.android.settings"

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
        private val WORDS = setOf(
            "settings", "securitycenter", "safecenter", "systemmanager", "permissionmanager", "mobilemanager",
            "permissioncontroller", "packageinstaller", "credentialmanager", "wallet", "bank", "banking",
            "authenticator", "authenticator2",
        )

        /**
         * What the rules above do not find. It has to name every app that `reasonToProtect` in
         * fc_phone names, which a test compares.
         */
        private val ALWAYS = setOf(
            "com.agilebits.onepassword",
            "com.amazon.venezia",
            "com.android.certinstaller",
            "com.android.keyguard",
            "com.android.managedprovisioning",
            "com.android.shell",
            "com.android.vending",
            "com.android.vpndialogs",
            "com.aurora.store",
            "com.authy.authy",
            "com.beemdevelopment.aegis",
            "com.callpod.android_apps.keeper",
            "com.dashlane",
            "com.duosecurity.duomobile",
            "com.google.android.apps.nbu.paisa.user",
            "com.google.android.apps.walletnfcrel",
            "com.google.android.gms",
            "com.heytap.market",
            "com.huawei.appmarket",
            "com.iqoo.secure",
            "com.lastpass.lpandroid",
            "com.onepassword.android",
            "com.oplus.battery",
            "com.paypal.android.p2pmobile",
            "com.revolut.revolut",
            "com.samsung.android.lool",
            "com.samsung.android.samsungpass",
            "com.samsung.android.samsungpassautofill",
            "com.samsung.android.sm",
            "com.samsung.android.spay",
            "com.samsung.android.spaymini",
            "com.sec.android.app.samsungapps",
            "com.squareup.cash",
            "com.termux",
            "com.topjohnwu.magisk",
            "com.transferwise.android",
            "com.venmo",
            "com.x8bit.bitwarden",
            "com.xiaomi.mipicks",
            "io.github.vvb2060.magisk",
            "keepass2android.keepass2android",
            "me.bmax.apatch",
            "me.weishu.kernelsu",
            "moe.shizuku.privileged.api",
            "org.fdroid.fdroid",
            "org.keepassdroid",
            "proton.android.pass",
        )
    }
}
