package ai.flutterclaw.fc_native.apps

import ai.flutterclaw.fc_native.IntentPage
import ai.flutterclaw.fc_native.IntentTarget
import ai.flutterclaw.fc_native.IntentsHostApi
import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.PageIntent
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.reporting
import android.app.KeyguardManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.net.Uri
import android.os.Bundle
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Starts pages of other apps. It says first which app that will be, and then starts that one and no
 * other. This app is never one of them: its pages would act as if the user had opened them.
 *
 * [opensFromAnywhere] tells whether Android lets this app do so while the user is in another one.
 */
class AppIntents(
    private val context: Context,
    private val isOnScreen: () -> Boolean = ::isAppOnScreen,
    private val worker: CoroutineDispatcher = Dispatchers.IO,
    private val opensFromAnywhere: () -> Boolean = { false },
) : IntentsHostApi {
    private val packages = context.packageManager

    override suspend fun resolve(intent: PageIntent): IntentTarget = withContext(worker) {
        find(intentOf(intent)).let {
            IntentTarget(it.activityInfo.packageName, it.loadLabel(), isChoice = it.isChoice)
        }
    }

    override suspend fun start(intent: PageIntent, expectedPackage: String) {
        if (context.getSystemService(KeyguardManager::class.java).isKeyguardLocked) {
            throw NativeError("locked", "The phone is locked")
        }
        val ready = withContext(worker) {
            val wanted = intentOf(intent)
            val found = find(wanted)
            if (found.activityInfo.packageName != expectedPackage) {
                throw Failures.notFound("Another app does this now")
            }
            if (found.isChoice) {
                Intent.createChooser(wanted, null).putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, ownPagesFor(wanted))
            } else {
                wanted.setComponent(ComponentName(expectedPackage, found.activityInfo.name))
            }
        }
        if (!isOnScreen() && !opensFromAnywhere()) throw Failures.background("The app is not on screen")
        reporting {
            try {
                context.startActivity(ready.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } catch (error: ActivityNotFoundException) {
                throw Failures.notFound("The page has gone")
            }
        }
    }

    override suspend fun pages(packageName: String): List<IntentPage> = withContext(worker) {
        if (packageName == context.packageName) throw Failures.protected("This app is not for agents")
        val declared = try {
            packages.getPackageInfo(packageName, PackageManager.GET_ACTIVITIES).activities.orEmpty()
        } catch (error: PackageManager.NameNotFoundException) {
            throw Failures.notFound("There is no such app")
        }
        val filters = AppManifest.of(context, packageName)
        declared.filter { it.exported && it.enabled && it.permission == null }.map {
            val page = filters[it.name]
            IntentPage(
                name = it.name,
                label = it.loadLabel(packages).toString(),
                actions = page?.actions.orEmpty().toList(),
                addresses = page?.addresses.orEmpty().toList(),
                types = page?.types.orEmpty().toList(),
            )
        }
    }

    private fun intentOf(wanted: PageIntent): Intent {
        val address = wanted.address?.let { Uri.parse(it).normalizeScheme() }
        // A page takes an intent without an action, and not one that it does not name.
        val hasData = address != null || wanted.type != null
        return Intent(wanted.action ?: if (hasData) Intent.ACTION_VIEW else null).apply {
            // Each of the setters for one of them clears the other.
            setDataAndType(address, wanted.type)
            putExtras(bundleOf(wanted.extras))
            val app = wanted.packageName ?: return@apply
            val page = wanted.page
            if (page == null) {
                setPackage(app)
            } else {
                component = ComponentName(app, if (page.startsWith(".")) app + page else page)
            }
        }
    }

    private fun bundleOf(extras: Map<String, Any>) = Bundle().apply {
        for ((name, value) in extras) {
            when (value) {
                is String -> putString(name, value)
                is Boolean -> putBoolean(name, value)
                // Small ones come as an Int and large ones as a Long, as most apps expect them.
                is Int -> putInt(name, value)
                is Long -> putLong(name, value)
                is Double -> putDouble(name, value)
                is List<*> -> putStringArray(name, value.map { it.toString() }.toTypedArray())
            }
        }
    }

    private fun find(intent: Intent): ResolveInfo {
        val found = packages.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
            ?: throw Failures.notFound("No app does this")
        if (found.activityInfo.packageName == context.packageName) {
            throw Failures.protected("This app is not for agents")
        }
        if (!found.activityInfo.exported) throw Failures.notFound("The page is not for other apps")
        return found
    }

    private fun ownPagesFor(intent: Intent): Array<ComponentName> =
        packages.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
            .filter { it.activityInfo.packageName == context.packageName }
            .map { ComponentName(it.activityInfo.packageName, it.activityInfo.name) }
            .toTypedArray()

    /** The system itself answers when the user has to choose. */
    private val ResolveInfo.isChoice get() = activityInfo.packageName == "android"

    private fun ResolveInfo.loadLabel() = activityInfo.applicationInfo.loadLabel(packages).toString()
}
