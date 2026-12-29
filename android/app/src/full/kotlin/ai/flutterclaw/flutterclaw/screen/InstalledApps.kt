package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.ScreenApp
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri

/** The apps with an icon, and what an agent could do with each of them. */
internal class InstalledApps(context: Context, private val guarded: ProtectedApps) {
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
                    isProtected = guarded.isProtected(app),
                    isBrowser = app in browsers,
                    isMessenger = app in messengers,
                )
            }
            .sortedBy { it.name.lowercase() }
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
