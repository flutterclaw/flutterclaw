package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenAccess
import ai.flutterclaw.fc_native.ScreenAccessChanged
import ai.flutterclaw.fc_native.ScreenApp
import ai.flutterclaw.fc_native.ScreenBarLabels
import ai.flutterclaw.fc_native.ScreenControlEnded
import ai.flutterclaw.fc_native.ScreenDirection
import ai.flutterclaw.fc_native.ScreenEvent
import ai.flutterclaw.fc_native.ScreenFinger
import ai.flutterclaw.fc_native.ScreenHostApi
import ai.flutterclaw.fc_native.ScreenKey
import ai.flutterclaw.fc_native.ScreenMark
import ai.flutterclaw.fc_native.ScreenQuestion
import ai.flutterclaw.fc_native.ScreenQuestionAnswered
import ai.flutterclaw.fc_native.ScreenSnapshot
import ai.flutterclaw.fc_native.ScreenWindowApp
import ai.flutterclaw.fc_native.apps.InstalledApps
import ai.flutterclaw.fc_native.apps.isAppOnScreen
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.core.reporting
import ai.flutterclaw.fc_native.pill.OverApps
import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Rect
import android.net.Uri
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * Lets an agent use other apps while the user watches. Nothing works without the bar that says
 * so, and nothing goes on after the user ended it. See [Supervision] and [ProtectedApps].
 *
 * Called on the main thread. What asks other apps runs on [worker], because the system waits
 * seconds for an app that hangs, and the button that stops all this has to work meanwhile.
 */
class ScreenControl internal constructor(
    private val context: Context,
    private val worker: CoroutineDispatcher,
    private val now: () -> Long = SystemClock::uptimeMillis,
    isOnScreen: () -> Boolean = ::isAppOnScreen,
    settings: SettingsGuard = SettingsGuard(context),
    private val overApps: OverApps = OverApps(),
) : ScreenHostApi {
    constructor(context: Context, overApps: OverApps) : this(context, Dispatchers.IO, overApps = overApps)

    private val outbox = EventOutbox<ScreenEvent>(keepsUnheard = false)
    private val accessState = AccessState(context)
    private val apps = ProtectedApps(context, settings)
    private val installed = InstalledApps(context, isOnScreen, isOperating = { service != null }, apps::isProtected, apps::careOf)
    private val reader = ScreenReader()
    private val stillness = Stillness(now)
    private val supervision = Supervision(
        context,
        MainScope(),
        now,
        ::appInFront,
        { lastAllowed },
        onAnswer = { answer ->
            if (answer.opensApp) openOurApp()
            outbox.send(ScreenQuestionAnswered(answer.question, answer.button, answer.text))
        },
        onEnded = { reason ->
            outbox.send(ScreenControlEnded(reason))
            hideControlBar()
        },
    )
    private val waking = Waking(context)
    private val oneAtATime = Mutex()

    private var service: ScreenService? = null

    /** The bar can be hidden before the service is there to show it. */
    private var isBarWanted = false

    @Volatile
    private var allowed = emptySet<String>()

    /** The settings keep their page while an agent is at it, and begin anew for the next one. */
    @Volatile
    private var isInSettings = false

    /** The app the agent has opened or looked at last. */
    @Volatile
    private var lastAllowed: String? = null

    /** How the last picture looked. */
    @Volatile
    private var look: IntArray? = null

    override fun events() = outbox.events

    override fun access(): ScreenAccess = accessState.current()

    override fun openAccessSettings() = reporting { accessState.openSettings() }

    override fun allowApps(packageNames: List<String>) {
        allowed = packageNames.toSet()
    }

    // region Looking

    override suspend fun snapshot(maxElements: Long, isSettled: Boolean) = act { service ->
        if (isSettled) supervision.untilTheirs { stillness.settle() } ?: throw paused()
        service.refreshCopies()
        stillness.looking()
        val front = service.activeWindow()
        val app = apps.nameOf(front.content())
        val isAllowed = app in allowed
        if (isAllowed) lastAllowed = ProtectedApps.appOf(app)
        val pages = if (isAllowed) service.reachableWindows().mapNotNull { readable(it.root) } else emptyList()
        val (elements, isComplete) = reader.read(pages.map { it.first }, maxElements.coerceIn(1, MOST_ELEMENTS).toInt())
        val size = screenSize(service)
        val bounds = front.bounds()
        ScreenSnapshot(
            packageName = app,
            appName = nameOf(app),
            isAllowed = isAllowed,
            windowId = front.id.toLong(),
            isDialog = bounds.width().toLong() * bounds.height() * 10 < size.x.toLong() * size.y * 8,
            isKeyboardOpen = service.isKeyboardOpen(),
            width = size.x.toLong(),
            height = size.y.toLong(),
            elements = elements,
            windowApps = pages.map { (_, name) -> ScreenWindowApp(name, nameOf(name), apps.careOf(name)) },
            wasTruncated = !isComplete,
            care = apps.careOf(app),
        )
    }

    /** Null for a window beside the one in front that is not for the agent. */
    private fun readable(root: AccessibilityNodeInfo?): Pair<AccessibilityNodeInfo, String>? =
        root?.let { apps.nameOrNull(it) }?.takeIf { it in allowed }?.let { root to it }

    private fun nameOf(app: String) = try {
        context.packageManager.run { getApplicationLabel(getApplicationInfo(ProtectedApps.appOf(app), 0)).toString() }
    } catch (_: PackageManager.NameNotFoundException) {
        app
    }

    /** Not one at a time either: a question must be able to end it. */
    override suspend fun awaitChange(mostMillis: Long): Boolean {
        checkTurn()
        return supervision.untilTheirs { stillness.next(mostMillis.coerceIn(0, MOST_WAIT_MILLIS)) }
            ?: throw if (supervision.isOn) paused() else stopped()
    }

    override suspend fun screenshot(maxSide: Long, quality: Long, marks: List<ScreenMark>) = act { service ->
        val before = hidden(service)
        val picture = ScreenPicture.take(service)
        // Meanwhile another app can have come to the front, or a page can have moved.
        val hidden = before + hidden(service)
        val side = maxSide.coerceIn(64, 4096).toInt()
        ScreenPicture.encode(picture, hidden, side, quality.toInt(), marks, look).let {
            look = it.look
            it.shot
        }
    }

    /** Where a picture must be black. Throws when something that is for no agent is anywhere on the screen. */
    internal fun hidden(service: ScreenService): List<Rect> {
        service.refreshCopies()
        val size = screenSize(service)
        val above = ArrayList<Rect>()
        return service.otherWindows().flatMap { window ->
            val bounds = window.bounds()
            val root = window.root
            val name = root?.let(apps::nameOf)
            // Keyboards offer codes that came in a message, and other apps lie above with what they want.
            if (root != null && (name in allowed || isSystemBar(root, bounds, size))) {
                above += bounds
                reader.hidden(root)
            } else {
                // An app that does not answer does not say what it shows either.
                above.fold(listOf(bounds)) { left, it -> left.flatMap { part -> part.without(it) } }
            }
        }
    }

    override suspend fun apps(isAll: Boolean): List<ScreenApp> = withContext(worker) { installed.list(isAll) }

    // endregion
    // region Touching

    override suspend fun tapElement(id: Long, isLong: Boolean, expectedPackage: String) =
        operate { tap(id, isLong, expectedPackage) }

    override suspend fun touch(fingers: List<ScreenFinger>, expectedPackage: String) =
        operate { touch(fingers, expectedPackage) }

    override suspend fun setText(
        id: Long,
        text: String,
        isAdded: Boolean,
        isSecret: Boolean,
        expectedPackage: String,
    ) = operate { write(id, text, isAdded, isSecret, expectedPackage) }

    override suspend fun scroll(id: Long?, direction: ScreenDirection, expectedPackage: String) =
        operate { scroll(id, direction, expectedPackage) }

    override suspend fun press(key: ScreenKey, expectedPackage: String?) = operate { press(key, expectedPackage) }

    private suspend fun <T> operate(action: suspend Operation.() -> T): T = act { service ->
        stillness.acting { Operation(service, apps, reader, supervision, screenSize(service), allowed).action() }
    }

    // endregion
    // region Opening

    override suspend fun openApp(packageName: String) {
        if (supervision.isOn) openAndWait(packageName) else openAlone(packageName)
    }

    override fun opensFromAnywhere() = installed.opensFromAnywhere()

    override suspend fun openAddress(address: String) = installed.openAddress(address)

    private suspend fun openAlone(packageName: String) {
        val launch = reporting { withContext(worker) { launchOf(packageName) } }
        installed.open(launch)
    }

    private fun launchOf(packageName: String): Intent {
        apps.check(packageName)
        // The settings would come back with the page where the user was last.
        val isAnew = packageName == ProtectedApps.SETTINGS && !(supervision.isOn && isInSettings)
        val more = if (isAnew) Intent.FLAG_ACTIVITY_CLEAR_TASK else 0
        return installed.launchOf(packageName).addFlags(more)
    }

    private suspend fun openAndWait(packageName: String) = act { service ->
        openAndWait(service, packageName, launchOf(packageName), isLink = false)
        if (packageName == ProtectedApps.SETTINGS) isInSettings = true
    }

    override suspend fun openLink(packageName: String, link: String) = act { service ->
        apps.check(packageName)
        if (packageName !in allowed) throw NativeError("protected", "The user has not allowed this app")
        // Only this app gets it, and there only a page that anybody may open with a link.
        val view = Intent(Intent.ACTION_VIEW, Uri.parse(link))
            .addCategory(Intent.CATEGORY_BROWSABLE)
            .setPackage(packageName)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            openAndWait(service, packageName, view, isLink = true)
        } catch (_: ActivityNotFoundException) {
            throw NativeError("notFound", "The app does not open such links")
        }
    }

    private suspend fun openAndWait(
        service: ScreenService,
        app: String,
        intent: Intent,
        isLink: Boolean,
    ) = stillness.acting {
        val before = service.appInFront()
        val wasThere = isLink && before == app
        checkAgentsTurn()
        service.startActivity(intent)
        // Until something changes this is still the page before it, perhaps the chat with another one.
        if (wasThere) stillness.change(LINK_MILLIS)
        val begun = now()
        while (supervision.isOn) {
            val front = service.appInFront()
            if (front == app) {
                lastAllowed = app
                return@acting
            }
            val waited = now() - begun
            // Something else came instead, such as a question of the system. The next look says what.
            if (waited >= OPEN_MILLIS && front != null && front != before) return@acting
            // Android can drop the request without a word, but a large app can also take this long.
            if (waited >= SLOW_OPEN_MILLIS) throw NativeError("failed", "The app did not open")
            stillness.change(OPEN_PAUSE_MILLIS)
        }
        throw stopped()
    }

    // endregion
    // region The bar

    override fun checkUnlocked(mayWake: Boolean) = waking.check(mayWake)

    override suspend fun showControlBar(
        agentName: String,
        step: String,
        labels: ScreenBarLabels,
        mayWake: Boolean,
    ) = oneAtATime.withLock {
        waking.check(mayWake)
        hideControlBar()
        isBarWanted = true
        val service = awaitService()
        try {
            if (isBarWanted) waking.wake(service)
            if (isBarWanted) {
                service.follow(true)
                overApps.isOperated = true
                supervision.start(service, agentName, step, labels)
            }
        } finally {
            if (!supervision.isOn) hideControlBar()
        }
        // The user or the app can have ended it before it was visible.
        if (!supervision.isOn) throw stopped()
    }

    override fun updateControlBar(step: String) = supervision.update(step)

    override fun hideControlBar() {
        isBarWanted = false
        supervision.stop()
        reader.forget()
        service?.follow(false)
        overApps.isOperated = false
        allowed = emptySet()
        isInSettings = false
        lastAllowed = null
        look = null
    }

    private suspend fun appInFront() = withContext(worker) { service?.appInFront() }

    // endregion
    // region The user

    /** Not one at a time: the action that waits here must not hold up the bar. */
    override suspend fun awaitTurn(): Boolean = supervision.awaitAgent() ?: throw stopped()

    override fun waitForUser(isWaiting: Boolean) = supervision.waitForUser(isWaiting)

    /** Never while a finger of the agent is on the screen or a picture is taken. */
    override suspend fun showQuestion(question: ScreenQuestion) = oneAtATime.withLock {
        checkUnlocked()
        if (!supervision.isOn) throw stopped()
        supervision.ask(question)
    }

    /** The user pressed a button for it, which no agent can. */
    private fun openOurApp() {
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return
        service?.startActivity(launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    override fun hideQuestion(id: String) = supervision.hideQuestion(id)

    // endregion
    // region Called by the service

    internal fun heard(event: AccessibilityEvent) = stillness.hear(event, context.packageName)

    internal fun connected(connected: ScreenService) {
        // The system can have bound both before one of them was switched off.
        if (!accessState.uses(connected)) return
        service = connected
        overApps.service = connected
        outbox.send(ScreenAccessChanged(ScreenAccess.ON))
    }

    internal fun disconnected(disconnected: ScreenService) {
        if (service !== disconnected) return
        hideControlBar()
        service = null
        overApps.service = null
        outbox.send(ScreenAccessChanged(access()))
    }

    // endregion

    /** [action] runs on [worker]. */
    private suspend fun <T> act(action: suspend (ScreenService) -> T): T = oneAtATime.withLock {
        val service = checkTurn()
        val outcome = runCatching { reporting { withContext(worker) { action(service) } } }
        // When the user ended it meanwhile, that is what the agent has to know, whatever came out.
        if (!supervision.isOn) throw stopped()
        outcome.getOrThrow()
    }

    private fun checkTurn(): ScreenService {
        checkUnlocked()
        val service = service ?: throw off()
        if (!supervision.isOn) throw stopped()
        if (!supervision.isAgentsTurn) throw paused()
        return service
    }

    /** Throws when the user has taken the phone or ended it, also in the middle of an action. */
    internal fun checkAgentsTurn() {
        if (!supervision.isAgentsTurn) throw paused()
    }

    private fun checkUnlocked() {
        if (context.getSystemService(KeyguardManager::class.java).isKeyguardLocked) {
            throw NativeError("locked", "The phone is locked")
        }
    }

    /** After the process has ended, the system connects a service that is on again, some seconds later. */
    private suspend fun awaitService(): ScreenService {
        repeat(CONNECT_LOOKS) {
            service?.let { return it }
            if (access() != ScreenAccess.ON) throw off()
            delay(CONNECT_PAUSE_MILLIS)
        }
        // Whoever asks for the access as well knows that it is on all the same.
        throw off()
    }

    private fun off() = NativeError("off", "Screen control is off")

    private fun stopped() = NativeError("stopped", "The user did not allow it or has ended it")

    private fun screenSize(service: AccessibilityService) = accessState.screenSize(service)

    private companion object {
        const val MOST_ELEMENTS = 1_000L
        const val MOST_WAIT_MILLIS = 60_000L
        const val CONNECT_LOOKS = 80
        const val CONNECT_PAUSE_MILLIS = 100L
        const val OPEN_MILLIS = 4_000L
        const val SLOW_OPEN_MILLIS = 12_000L
        const val OPEN_PAUSE_MILLIS = 150L
        const val LINK_MILLIS = 1_500L
    }
}
