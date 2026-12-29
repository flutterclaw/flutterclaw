package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenAccess
import ai.flutterclaw.fc_native.ScreenAccessChanged
import ai.flutterclaw.fc_native.ScreenApp
import ai.flutterclaw.fc_native.ScreenBarLabels
import ai.flutterclaw.fc_native.ScreenControlEnded
import ai.flutterclaw.fc_native.ScreenEvent
import ai.flutterclaw.fc_native.ScreenHostApi
import ai.flutterclaw.fc_native.ScreenKey
import ai.flutterclaw.fc_native.ScreenQuestion
import ai.flutterclaw.fc_native.ScreenQuestionAnswered
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.core.reporting
import android.accessibilityservice.AccessibilityService
import android.app.ActivityManager
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.graphics.Point
import android.graphics.Rect
import android.os.SystemClock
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
    now: () -> Long = SystemClock::uptimeMillis,
    private val isOnScreen: () -> Boolean = ::isAppOnScreen,
) : ScreenHostApi {
    constructor(context: Context) : this(context, Dispatchers.IO)

    private val outbox = EventOutbox<ScreenEvent>(keepsUnheard = false)
    private val accessState = AccessState(context)
    private val apps = ProtectedApps(context)
    private val reader = ScreenReader(context.packageManager, apps)
    private val supervision = Supervision(
        context,
        MainScope(),
        now,
        ::appInFront,
        onAnswer = { question, button ->
            if (button.opensApp) openOurApp()
            outbox.send(ScreenQuestionAnswered(question, button.id))
        },
        onEnded = { reason ->
            outbox.send(ScreenControlEnded(reason))
            hideControlBar()
        },
    )
    private val oneAtATime = Mutex()

    private var service: ScreenService? = null

    /** The bar can be hidden before the service is there to show it. */
    private var isBarWanted = false

    override fun events() = outbox.events

    override fun access(): ScreenAccess = accessState.current()

    override fun openAccessSettings() = reporting { accessState.openSettings() }

    // region Looking

    override suspend fun snapshot(maxElements: Long) = act { service ->
        service.refreshCopies()
        reader.read(service.activeRoot(), screenSize(service), maxElements.coerceIn(1, MOST_ELEMENTS).toInt())
    }

    override suspend fun screenshot(maxSide: Long, quality: Long) = act { service ->
        val before = secrets(service)
        val picture = ScreenPicture.take(service)
        // Meanwhile another app can have come to the front, or a page can have moved.
        val hidden = before + secrets(service)
        ScreenPicture.encode(picture, hidden, maxSide.coerceIn(64, 4096).toInt(), quality.toInt())
    }

    /** Where a picture must be black. Throws when a protected app is anywhere on the screen. */
    private fun secrets(service: ScreenService): List<Rect> {
        service.refreshCopies()
        return service.otherWindows().flatMap { window ->
            // An app that does not answer does not say what it shows either.
            val root = window.root ?: return@flatMap listOf(window.bounds())
            apps.check(root)
            reader.passwords(root)
        }
    }

    override suspend fun apps(): List<ScreenApp> = withContext(worker) { InstalledApps(context, apps).all() }

    // endregion
    // region Touching

    override suspend fun tapElement(id: Long, expectedPackage: String) = act { service ->
        val node = reader.element(id)
        inFront(service, expectedPackage)
        node.packageName?.toString()?.let(apps::check)
        val middle = Hands.middle(ScreenReader.boundsOf(node))
        onMain { TouchMark.show(service, middle) }
        if (!Hands(service).click(node)) touch(service, middle, middle, TAP_MILLIS, expectedPackage)
    }

    override suspend fun tap(x: Long, y: Long, holdMillis: Long, expectedPackage: String) = act { service ->
        val at = Point(x.toInt(), y.toInt())
        onMain { TouchMark.show(service, at) }
        touch(service, at, at, maxOf(TAP_MILLIS, holdMillis), expectedPackage)
    }

    override suspend fun swipe(
        fromX: Long,
        fromY: Long,
        toX: Long,
        toY: Long,
        millis: Long,
        expectedPackage: String,
    ) = act { service ->
        val from = Point(fromX.toInt(), fromY.toInt())
        touch(service, from, Point(toX.toInt(), toY.toInt()), millis, expectedPackage)
    }

    override suspend fun setText(id: Long, text: String, expectedPackage: String) = act { service ->
        val node = reader.element(id)
        inFront(service, expectedPackage)
        if (ScreenReader.isPassword(node)) throw NativeError("protected", "Agents cannot fill in passwords")
        Hands(service).write(node, text)
    }

    override suspend fun press(key: ScreenKey, expectedPackage: String?) = act { service ->
        val hands = Hands(service)
        when (key) {
            // These lead out of a protected app as well, so nobody is stuck in one.
            ScreenKey.BACK -> hands.press(AccessibilityService.GLOBAL_ACTION_BACK)
            ScreenKey.HOME -> hands.press(AccessibilityService.GLOBAL_ACTION_HOME)
            ScreenKey.RECENTS -> hands.press(AccessibilityService.GLOBAL_ACTION_RECENTS)
            ScreenKey.NOTIFICATIONS -> hands.press(AccessibilityService.GLOBAL_ACTION_NOTIFICATIONS)
            ScreenKey.QUICK_SETTINGS -> hands.press(AccessibilityService.GLOBAL_ACTION_QUICK_SETTINGS)
            ScreenKey.ENTER -> {
                val root = inFront(service, expectedPackage)
                val field = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
                    ?: throw NativeError("failed", "No field is selected")
                hands.enter(field)
            }
        }
    }

    override suspend fun openApp(packageName: String) {
        if (supervision.isOn) openAndWait(packageName) else openAlone(packageName)
    }

    /** What the user could do as well: from this app to another one, where nothing is touched. */
    private suspend fun openAlone(packageName: String) {
        checkUnlocked()
        val launch = reporting { withContext(worker) { launchOf(packageName) } }
        // Android drops the request of an app that is not there, without a word.
        if (!isOnScreen()) throw NativeError("background", "The app is not on screen")
        context.startActivity(launch)
    }

    private fun launchOf(packageName: String): Intent {
        apps.check(packageName)
        val launch = context.packageManager.getLaunchIntentForPackage(packageName)
            ?: throw NativeError("notFound", "There is no such app")
        return launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    private suspend fun openAndWait(packageName: String) = act { service ->
        service.startActivity(launchOf(packageName))
        // Android can drop the request without a word.
        repeat(OPEN_LOOKS) {
            if (service.appInFront() == packageName) return@act
            delay(OPEN_PAUSE_MILLIS)
        }
        throw NativeError("failed", "The app did not open")
    }

    /**
     * The page in front, when it is still that of the app the agent has looked at. Something can
     * have come between, such as the question for a permission.
     */
    private fun inFront(service: ScreenService, expected: String?): AccessibilityNodeInfo {
        val root = service.activeRoot().also(apps::checkTouch)
        if (root.packageName?.toString() != expected) throw NativeError("notFound", "Another app is in front now")
        return root
    }

    /** The point that is touched decides which app is asked for its protection. */
    private suspend fun touch(service: ScreenService, from: Point, to: Point, millis: Long, expected: String) {
        val size = screenSize(service)
        if (listOf(from, to).any { it.x !in 0 until size.x || it.y !in 0 until size.y }) {
            throw NativeError("failed", "The point is not on the screen")
        }
        onMain { supervision.makeRoomFor(from, to) }
        val target = service.otherWindows().firstOrNull { it.bounds().contains(from.x, from.y) }
            ?: throw NativeError("failed", "There is nothing at this point")
        apps.checkTouch(target.root ?: throw NativeError("failed", "The app does not say what is there"))
        inFront(service, expected)
        // The user can have taken the phone while the bar made room.
        if (!supervision.isAgentsTurn) throw paused()
        if (supervision.duringOwnTouch { Hands(service).touch(from, to, millis) }) return
        // Only a finger of the user interrupts ours.
        onMain { supervision.pause(expected) }
        throw paused()
    }

    // endregion
    // region The bar

    override suspend fun showControlBar(
        agentName: String,
        step: String,
        labels: ScreenBarLabels,
    ) = oneAtATime.withLock {
        checkUnlocked()
        hideControlBar()
        isBarWanted = true
        val service = awaitService()
        try {
            if (isBarWanted) {
                service.keepsCopies(true)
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
        service?.keepsCopies(false)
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

    internal fun connected(connected: ScreenService) {
        service = connected
        outbox.send(ScreenAccessChanged(ScreenAccess.ON))
    }

    internal fun disconnected(disconnected: ScreenService) {
        if (service !== disconnected) return
        hideControlBar()
        service = null
        outbox.send(ScreenAccessChanged(access()))
    }

    // endregion

    /** [action] runs on [worker]. */
    private suspend fun <T> act(action: suspend (ScreenService) -> T): T = oneAtATime.withLock {
        checkUnlocked()
        val service = service ?: throw off()
        if (!supervision.isOn) throw stopped()
        if (!supervision.isAgentsTurn) throw paused()
        val outcome = runCatching { reporting { withContext(worker) { action(service) } } }
        // When the user ended it meanwhile, that is what the agent has to know, whatever came out.
        if (!supervision.isOn) throw stopped()
        outcome.getOrThrow()
    }

    private suspend fun onMain(action: suspend () -> Unit) = withContext(Dispatchers.Main.immediate) { action() }

    private fun checkUnlocked() {
        if (context.getSystemService(KeyguardManager::class.java).isKeyguardLocked) {
            throw NativeError("locked", "The phone is locked")
        }
    }

    /** After a start of the process, the system needs a moment to connect a service that is on. */
    private suspend fun awaitService(): ScreenService {
        repeat(CONNECT_LOOKS) {
            service?.let { return it }
            if (access() != ScreenAccess.ON) throw off()
            delay(CONNECT_PAUSE_MILLIS)
        }
        throw off()
    }

    private fun off() = NativeError("off", "Screen control is off")

    private fun stopped() = NativeError("stopped", "The user did not allow it or has ended it")

    private fun paused() = NativeError("paused", "The user has the phone")

    private fun screenSize(service: AccessibilityService) = accessState.screenSize(service)

    private companion object {
        const val MOST_ELEMENTS = 1_000L
        const val TAP_MILLIS = 60L
        const val CONNECT_LOOKS = 20
        const val CONNECT_PAUSE_MILLIS = 100L
        const val OPEN_LOOKS = 20
        const val OPEN_PAUSE_MILLIS = 150L
    }
}

/** True only for what the user sees: a service that runs has another importance. */
private fun isAppOnScreen(): Boolean {
    val process = ActivityManager.RunningAppProcessInfo()
    ActivityManager.getMyMemoryState(process)
    return process.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
}
