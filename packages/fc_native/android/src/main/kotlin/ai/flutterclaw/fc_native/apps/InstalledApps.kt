package ai.flutterclaw.fc_native.apps

import ai.flutterclaw.fc_native.ScreenApp
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.reporting
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri

/**
 * The apps with an icon, and what an agent could do with each of them. [isProtected] tells those
 * that no agent may use, where agents can use apps at all.
 */
class InstalledApps(
    private val context: Context,
    private val isOnScreen: () -> Boolean = ::isAppOnScreen,
    private val isProtected: (String) -> Boolean = { false },
) {
    private val packages = context.packageManager

    /** Asks the system about every app, which takes a moment. */
    fun all(): List<ScreenApp> {
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val browsers = thatOpen("https://example.com")
        val messengers = CHATS.flatMapTo(mutableSetOf(), ::thatOpen)
        return packages.queryIntentActivities(launcher, 0)
            .distinctBy { it.activityInfo.packageName }
            .map {
                val app = it.activityInfo.packageName
                ScreenApp(
                    packageName = app,
                    name = it.loadLabel(packages).toString(),
                    isProtected = isProtected(app),
                    isBrowser = app in browsers,
                    isMessenger = app in messengers,
                )
            }
            .sortedBy { it.name.lowercase() }
    }

    fun launchOf(packageName: String): Intent {
        val launch = packages.getLaunchIntentForPackage(packageName) ?: throw Failures.notFound("There is no such app")
        return launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    /** What the user could do as well: from this app to another one, where nothing is touched. */
    fun open(launch: Intent) {
        // Android drops the request of an app that is not there, without a word.
        if (!isOnScreen()) throw Failures.background("The app is not on screen")
        reporting { context.startActivity(launch) }
    }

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
