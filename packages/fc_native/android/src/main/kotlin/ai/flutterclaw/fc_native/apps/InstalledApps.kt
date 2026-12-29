package ai.flutterclaw.fc_native.apps

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenApp
import ai.flutterclaw.fc_native.ScreenCare
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.reporting
import android.app.ActivityManager
import android.app.KeyguardManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings

/**
 * The apps of the phone, and what an agent could do with each of them. [isProtected] tells those
 * that no agent may use, and [careOf] those that the user has to allow by name. While [isOperating], the system lets this app open others at any time.
 */
class InstalledApps(
    private val context: Context,
    private val isOnScreen: () -> Boolean,
    private val isOperating: () -> Boolean,
    private val isProtected: (String) -> Boolean,
    private val careOf: (String) -> ScreenCare? = { null },
) {
    private val packages = context.packageManager

    /** Asks the system about every app, which takes a moment. With [isAll] also those without an icon. */
    fun list(isAll: Boolean): List<ScreenApp> {
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val browsers = thatOpen("https://example.com")
        val messengers = CHATS.flatMapTo(mutableSetOf(), ::thatOpen)
        fun entry(app: ApplicationInfo, name: CharSequence, hasIcon: Boolean) = ScreenApp(
            packageName = app.packageName,
            name = name.toString(),
            isProtected = isProtected(app.packageName),
            isBrowser = app.packageName in browsers,
            isMessenger = app.packageName in messengers,
            isSystem = app.flags and ApplicationInfo.FLAG_SYSTEM != 0,
            hasIcon = hasIcon,
            care = careOf(app.packageName),
        )
        val withIcon = packages.queryIntentActivities(launcher, 0)
            .distinctBy { it.activityInfo.packageName }
            .map { entry(it.activityInfo.applicationInfo, it.loadLabel(packages), hasIcon = true) }
        val known = withIcon.mapTo(mutableSetOf()) { it.packageName }
        val others = if (!isAll) emptyList() else {
            packages.getInstalledApplications(0)
                .filter { it.packageName !in known }
                .map { entry(it, it.loadLabel(packages), hasIcon = false) }
        }
        return (withIcon + others).sortedBy { it.name.lowercase() }
    }

    fun launchOf(packageName: String): Intent {
        val launch = packages.getLaunchIntentForPackage(packageName) ?: throw Failures.notFound("There is no such app")
        return launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    /** Android lets an app do this that operates others, or that may show itself above them. */
    fun opensFromAnywhere() = isOperating() || Settings.canDrawOverlays(context)

    /** What the user could do as well: from one app to another one, where nothing is touched. */
    fun open(launch: Intent) {
        // Otherwise it would wait there until the user has forgotten it.
        if (context.getSystemService(KeyguardManager::class.java).isKeyguardLocked) {
            throw NativeError("locked", "The phone is locked")
        }
        // Android drops the request of an app that is not there, without a word.
        if (!isOnScreen() && !opensFromAnywhere()) throw Failures.background("The app is not on screen")
        reporting {
            try {
                context.startActivity(launch)
            } catch (_: ActivityNotFoundException) {
                throw Failures.notFound("No app opens this")
            }
        }
    }

    fun openAddress(address: String) =
        open(Intent(Intent.ACTION_VIEW, Uri.parse(address)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

    /** Without the flag it would be the browser that the user prefers, and no other. */
    private fun thatOpen(link: String): Set<String> {
        val view = Intent(Intent.ACTION_VIEW, Uri.parse(link)).addCategory(Intent.CATEGORY_BROWSABLE)
        return packages.queryIntentActivities(view, PackageManager.MATCH_ALL)
            .mapTo(mutableSetOf()) { it.activityInfo.packageName }
    }

    private companion object {
        /** Of the messengers in which agents answer. The manifest names the schemes. */
        val CHATS = listOf("tg://resolve", "sgnl://signal.me", "whatsapp://send", "discord://app", "slack://open")
    }
}

/** True only for what the user sees: a service that runs has another importance. */
fun isAppOnScreen(): Boolean {
    val process = ActivityManager.RunningAppProcessInfo()
    ActivityManager.getMyMemoryState(process)
    return process.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
}
