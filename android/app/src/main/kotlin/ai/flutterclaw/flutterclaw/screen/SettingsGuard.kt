package ai.flutterclaw.flutterclaw.screen

import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.content.res.Resources
import android.os.Build
import android.view.accessibility.AccessibilityNodeInfo

/**
 * Tells the pages of the settings that give rights to apps, or take away what protects the phone,
 * from those that change its sound or its light.
 *
 * A page says what it is only with its title. The settings hold these titles in every language, so
 * they are asked for them, and without an answer all of their pages count as such.
 */
internal class SettingsGuard(
    private val context: Context,
    /** The titles by their names, as far as the settings of the phone have them. */
    private val titlesIn: (language: Configuration) -> Map<String, String> = { titlesOf(context, it) },
) {
    enum class Page {
        FREE,

        /** The user allows these by themselves. */
        RIGHTS,

        /** The lock of the phone, and wherever the rights of this app are. */
        NEVER,
    }

    private class Titles(
        val language: Configuration,
        val guarded: Set<String>,
        val lock: Set<String>,
        val areKnown: Boolean,
    )

    @Volatile
    private var latest: Titles? = null

    /** Whether the pages can be told apart on this phone. */
    val areKnown get() = titles().areKnown

    fun kindOf(root: AccessibilityNodeInfo): Page {
        val titles = titles()
        val said = ArrayList<String>()
        root.window?.title?.let { said += it.toString() }
        val isSeen = root.walk { node, _ ->
            val words = wordsOf(node)
            if (words.isNotEmpty() && isTitle(node)) said += words
            words.none(::isOurs)
        }
        if (!isSeen) return Page.NEVER
        val names = said.map(::plain).filter { it.isNotEmpty() }
        return when {
            names.any { it in titles.lock || LOCK_IN_ENGLISH.containsMatchIn(it) } -> Page.NEVER
            // One that does not say what it is could be any of them.
            !titles.areKnown || names.isEmpty() -> Page.RIGHTS
            names.any { it in titles.guarded || ENGLISH.containsMatchIn(it) } -> Page.RIGHTS
            else -> Page.FREE
        }
    }

    /** Whether this app stands anywhere in [root], or it is too large to know. */
    fun namesUs(root: AccessibilityNodeInfo) = !root.walk { node, _ -> wordsOf(node).none(::isOurs) }

    private fun wordsOf(node: AccessibilityNodeInfo) =
        listOfNotNull(node.text, node.contentDescription).map { it.toString() }

    private val ourName by lazy { context.applicationInfo.loadLabel(context.packageManager).toString().let(::plain) }

    private fun isOurs(words: String) = plain(words).contains(ourName)

    /** What stands above a page. The rows of a list have a parent that can be clicked. */
    private fun isTitle(node: AccessibilityNodeInfo): Boolean {
        val id = node.viewIdResourceName.orEmpty().substringAfter('/')
        val isHeading = Build.VERSION.SDK_INT >= 28 && node.isHeading
        if (isHeading || TITLES.any(id::contains)) return true
        return node.parent?.viewIdResourceName.orEmpty().substringAfter('/') in BARS
    }

    private fun titles(): Titles {
        // The settings speak the language of the phone, and this app can have another one.
        val language = Resources.getSystem().configuration
        latest?.takeIf { it.language.locales == language.locales }?.let { return it }
        val found = titlesIn(language)
        val (lock, others) = found.entries.partition { it.key in LOCK }
        fun namesOf(titles: List<Map.Entry<String, String>>) =
            titles.map { plain(it.value) }.filterTo(HashSet()) { it.isNotEmpty() }
        return Titles(
            Configuration(language),
            guarded = namesOf(others),
            lock = namesOf(lock),
            areKnown = NEEDED.all { !found[it].isNullOrEmpty() },
        ).also { latest = it }
    }

    private fun plain(title: String) = title.replace(UNSEEN, "").replace(BLANKS, " ").trim().lowercase()

    private companion object {
        // Hard spaces are none for Kotlin, and nobody sees a soft hyphen.
        val BLANKS = Regex("[\\s\\p{Z}]+")
        val UNSEEN = Regex("\\p{Cf}")

        /** Parts of the ids of what shows a title, in the settings of Android and of phone makers. */
        val TITLES = listOf("collapsing_toolbar", "action_bar_title", "toolbar_title", "entity_header_title", "alertTitle")
        val BARS = setOf("action_bar", "toolbar", "collapsing_toolbar", "main_content_header")

        /** Without these the settings are not those we know. */
        val NEEDED = listOf("accessibility_settings", "development_settings_title")

        /** What unlocks the phone. */
        val LOCK = setOf(
            "lock_settings_title", "unlock_set_unlock_launch_picker_title", "lock_settings_picker_title",
            "security_settings_fingerprint_preference_title", "security_settings_fingerprint_settings_preference_title",
            "security_settings_face_preference_title", "security_settings_face_settings_preference_title",
            "security_settings_biometric_preference_title", "manage_trust_agents", "trust_agents_title",
            "screen_pinning_title",
        )

        /** How the settings of Android call the titles. Not every version has all of them. */
        val NAMES = NEEDED + LOCK + listOf(
            // Rights of apps.
            "special_access", "app_special_access_title", "app_permissions", "manage_device_admin",
            "device_admin_settings_title", "add_device_admin", "add_device_admin_msg", "device_admin_add_title",
            "manage_notification_access_title", "notification_access_detail_switch", "usage_access",
            "usage_access_title", "system_alert_window_settings", "install_other_apps",
            "external_source_switch_title", "manage_external_storage_title", "write_settings",
            "write_system_settings", "write_settings_title", "premium_sms_access", "manage_zen_access_title",
            "zen_access_detail_switch", "vr_listeners_title", "change_wifi_state_title", "full_screen_intent_title",
            "interact_across_profiles_title", "media_management_apps_title", "turn_screen_on_title",
            "credential_management_app_settings_title", "app_default_dashboard_title", "default_apps_title",
            "accessibility_service_master_switch_title", "accessibility_shortcut_title",
            "accessibility_global_gesture_preference_title", "accessibility_downloaded_services_title",
            "user_installed_services_category_title", "assist_and_voice_input_title", "default_assist_title",
            // Who may use the phone, and what is on it.
            "security_settings_title", "security_dashboard_title", "security_advanced_settings",
            "security_header", "privacy_dashboard_title", "privacy_settings_title", "safety_center_title",
            "sim_lock_settings", "sim_lock_settings_title", "sim_pin_lock",
            "encryption_and_credential_settings_title", "encryption_settings_title", "credentials_title",
            "credentials_install", "trusted_credentials", "user_credentials", "credentials_reset",
            "account_settings_title", "account_dashboard_title", "account_dashboard_default_title",
            "add_account_label", "autofill_app", "default_autofill_app", "credman_picker_title", "credman_app_title",
            "user_settings_title", "users_and_accounts_title", "user_add_user", "managed_profile_settings_title",
            "enterprise_privacy_settings", "financed_privacy_settings",
            // What cannot be undone, and what listens to another computer.
            "reset_dashboard_title", "main_clear_title", "master_clear_title", "main_clear_short_title",
            "master_clear_short_title", "main_clear_confirm_title", "reset_app_preferences",
            "reset_app_preferences_title", "reset_network_title", "reset_esim_title", "backup_data_title",
            "enable_adb", "enable_adb_wireless", "adb_wireless_settings", "adb_warning_title",
            "dev_settings_warning_title", "confirm_enable_oem_unlock_title", "oem_unlock_enable",
            "vpn_title", "vpn_settings_title", "vpn_create", "private_dns_settings_title",
            "select_private_dns_configuration_title",
            // Money.
            "nfc_payment_settings_title", "nfc_default_payment_settings_title",
        )

        private fun titlesOf(context: Context, language: Configuration): Map<String, String> = try {
            val theirs = context.createPackageContext(ProtectedApps.SETTINGS, 0)
                .createConfigurationContext(language).resources
            NAMES.mapNotNull { name ->
                @Suppress("DiscouragedApi") // They are not ours, so there is no other way.
                val id = theirs.getIdentifier(name, "string", ProtectedApps.SETTINGS)
                if (id == 0) null else name to theirs.getString(id)
            }.toMap()
        } catch (_: PackageManager.NameNotFoundException) {
            emptyMap()
        } catch (_: Resources.NotFoundException) {
            emptyMap()
        }

        /** For titles with another name inside, and for what phone makers have added in English. */
        val LOCK_IN_ENGLISH = Regex("screen lock|lock screen|biometric|fingerprint|face (?:unlock|recognition)")
        val ENGLISH = Regex(
            "accessibility|developer options|device admin|special (?:app )?access|notification access|usage access|" +
                "(?:over|on top of) other apps|appear on top|unknown apps|all files access|modify system settings|" +
                "installed (?:apps|services)$|permission|security|privacy|credential|certificate|password|passkey|\\bvpn\\b|" +
                "factory|\\bresets?\\b|erase|debugging|accounts?\\b|contactless|payment|multiple users",
        )
    }
}
