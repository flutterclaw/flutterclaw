package ai.flutterclaw.journeys

import android.app.UiAutomation
import android.graphics.Bitmap
import android.graphics.Point
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.Configurator
import androidx.test.uiautomator.UiDevice
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import kotlin.math.abs

private const val APP = "ai.flutterclaw.flutterclaw"

/** Long, because the machines of a build server are slow and shared. */
private const val PATIENCE = 30_000L

/** Two pictures that differ less, in percent, show the same. */
private const val STILL = 1

/** How long something may take to come to rest once it is there. */
private const val REST = 3_000L

/** Why a step could not be taken. */
class Lost(message: String) : Exception(message) {
    override fun toString() = message.orEmpty()
}

/**
 * Uses the phone the way a person does who hears its screen: by the names of what is on it.
 * [companion] is the address of the program that plays everything around the phone. It runs on the
 * computer.
 */
class Walker(private val companion: String?) {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val automation
        get() = instrumentation.getUiAutomation(UiAutomation.FLAG_DONT_SUPPRESS_ACCESSIBILITY_SERVICES)
    private val device: UiDevice

    /** The directory for pictures. */
    val output: File = instrumentation.targetContext.getExternalFilesDir(null)!!

    /** What the companion said last. */
    private var answer = ""

    /** The last touch, until something has come of it. */
    private var touch: Touch? = null

    /**
     * Where the finger moved a list last. A wide window has two of them, and somebody who looks for
     * something goes on in the same one, until they touch what they were looking for.
     */
    private var column: Int? = null

    /** What was strange about the last step, although it went well. */
    var remark: String? = null
        private set

    /**
     * Nothing that can be touched is smaller than this, unless the edge of the page cuts it off:
     * there the space around the button at the bottom covers it.
     */
    private val leastSize = 24 * instrumentation.targetContext.resources.displayMetrics.density

    init {
        // An orb that breathes never lets the screen come to rest.
        Configurator.getInstance().waitForIdleTimeout = 0
        // Otherwise the system turns off the service with which agents use other apps.
        Configurator.getInstance().uiAutomationFlags = UiAutomation.FLAG_DONT_SUPPRESS_ACCESSIBILITY_SERVICES
        device = UiDevice.getInstance(instrumentation)
    }

    fun shell(command: String): String = device.executeShellCommand(command)

    fun take(step: Step) {
        val argument = step.argument.replace("\$answer", answer)
        remark = null
        // After these the same screen no longer means that nothing has come of the last touch.
        if (step.verb in setOf("open", "kill", "leave", "return", "back", "link", "turn")) {
            touch = null
        }
        when (step.verb) {
            "open" -> {
                // An app that ends in front of the user again and again looks like one that crashes.
                leave()
                shell("am force-stop $APP")
                shell("setprop debug.flutterclaw.tour ${argument.ifEmpty { "samples" }}")
                shell("am start -W -n $APP/.MainActivity")
                column = null
            }
            "tap" -> tap(argument)
            "hold" -> reach(argument).middle.let { device.swipe(it.x, it.y, it.x, it.y, 200) }
            "see" -> find(argument)
            "await" -> find(argument, 300_000)
            "read" -> answer = find(argument).said
            "gone" -> waitFor("“$argument” is still there") { look(argument) == null }
            "write" -> write(argument)
            "type" -> type(argument)
            "keyboard" ->
                if (argument == "up") awaitKeyboard()
                else waitFor("The keyboard is still there") { keyboardTop() == null }
            "back" -> device.pressBack()
            "drag" -> {
                val words = argument.split(" ", limit = 2)
                // What it starts at can still be missing because the last touch was lost.
                val start = words.getOrNull(1)?.let { find(it).middle }
                touch = null
                drag(if (words[0] == "up") -0.3 else 0.3, start)
                start?.let { column = it.x }
            }
            "turn" ->
                if (argument == "landscape") device.setOrientationLandscape()
                else device.setOrientationPortrait()
            "leave" -> leave()
            "return" -> shell("am start -n $APP/.MainActivity")
            // The images of the emulator have this. `run-as` is for debug builds only.
            "kill" -> shell("su 0 kill -9 ${shell("pidof $APP").trim()}")
            "link" -> shell("am start -a android.intent.action.VIEW -d $argument")
            "allow" -> tap(argument)
            "allow-if-asked" -> if (look(argument) != null) tap(argument)
            "shell" -> answer = shell(argument).trim()
            "ask" -> answer = ask(argument)
            "shot" -> shoot(argument)
            else -> throw Lost("Nobody knows how to do this")
        }
    }

    // Looking

    private class Touch(val place: Point, val before: Bitmap)

    private class Thing(val node: AccessibilityNodeInfo, val said: String) {
        val frame = Rect().also(node::getBoundsInScreen)
        val middle = Point(frame.centerX(), frame.centerY())
        val canBeTouched = node.isClickable || node.isEditable
        var isCovered = false
    }

    private fun find(name: String, patience: Long = PATIENCE): Thing {
        val late = SystemClock.uptimeMillis() + PATIENCE / 3
        var found: Thing? = null
        waitFor("“$name” is not there", patience) {
            // Twice, because while a page moves one look can find what the next one misses.
            found = look(name)?.let { look(name) }
            if (found == null && SystemClock.uptimeMillis() > late) touchAgain()
            found != null
        }
        return found!!
    }

    /** What is called [name]: exactly, or at the beginning, or somewhere. Of several the one on top. */
    private fun look(name: String): Thing? {
        val found = List(3) { mutableListOf<Thing>() }
        // What comes later is on top.
        val all = mutableListOf<AccessibilityNodeInfo>()
        everything { node, _ ->
            all += node
            val said = node.said()
            val fit =
                when {
                    name in said -> 0
                    said.any { it.startsWith(name) } -> 1
                    said.any { it.contains(name) } -> 2
                    else -> null
                }
            val frame = Rect().also(node::getBoundsInScreen)
            if (fit != null && !frame.isEmpty) found[fit] += Thing(node, said.joinToString(" "))
        }
        val best = found.firstOrNull { it.isNotEmpty() } ?: return null
        val thing = best.lastOrNull { it.canBeTouched } ?: best.last()
        val inside = generateSequence(listOf(thing.node)) { nodes ->
            nodes.flatMap { node -> (0 until node.childCount).mapNotNull(node::getChild) }
                .ifEmpty { null }
        }.flatten().toSet()
        val isCut = minOf(thing.frame.width(), thing.frame.height()) < leastSize
        // A long list goes on under the bars, and at the lower edge the finger belongs to the system.
        val isAtTheEdge = thing.middle.y > device.displayHeight - leastSize
        thing.isCovered =
            isCut || isAtTheEdge || all.drop(all.indexOf(thing.node) + 1).any { node ->
                (node.isClickable || !node.isEnabled) && node !in inside &&
                    Rect().also(node::getBoundsInScreen).contains(thing.middle.x, thing.middle.y)
            }
        return thing
    }

    /** Calls [visit] with every node a screen reader finds, from the lowest window to the one on top. */
    private fun everything(visit: (AccessibilityNodeInfo, Int) -> Unit) {
        if (Build.VERSION.SDK_INT >= 34) automation.clearCache()
        fun walk(node: AccessibilityNodeInfo, depth: Int) {
            if (!node.isVisibleToUser) return
            visit(node, depth)
            for (index in 0 until node.childCount) node.getChild(index)?.let { walk(it, depth + 1) }
        }
        automation.windows
            .filter { it.type != AccessibilityWindowInfo.TYPE_INPUT_METHOD }
            .sortedBy { it.layer }
            .forEach { window -> window.root?.let { walk(it, 0) } }
    }

    private fun AccessibilityNodeInfo.said() =
        listOfNotNull(
                text,
                contentDescription,
                hintText,
                if (Build.VERSION.SDK_INT >= 30) stateDescription else null,
                if (Build.VERSION.SDK_INT >= 28) tooltipText else null,
            )
            .map { it.toString() }
            .filter { it.isNotEmpty() }

    /**
     * What is called [name], once it stays where it is: a page that still moves puts something else
     * under the finger. What is not on the screen may be further down.
     */
    private fun reach(name: String): Thing {
        rested(name, PATIENCE / 3)?.let { return it }
        if (touchAgain()) rested(name, PATIENCE / 3)?.let { return it }
        repeat(8) {
            drag(-0.3)
            rested(name, 1_000)?.let { return it }
        }
        return find(name)
    }

    /** Null when nothing that can be touched is called [name] after [patience]. */
    private fun rested(name: String, patience: Long): Thing? {
        val end = SystemClock.uptimeMillis() + patience
        var last: Thing? = null
        while (SystemClock.uptimeMillis() < if (last == null) end else end + REST) {
            // A title like “Name and key” is no field “Name”, which may be further down.
            val thing = look(name)?.takeIf { found -> found.canBeTouched && !found.isCovered }
            if (thing != null && thing.middle == last?.middle) return thing
            last = thing
            SystemClock.sleep(200)
        }
        // Something that never rests, such as an orb that breathes.
        return last
    }

    private fun waitFor(problem: String, patience: Long = PATIENCE, isDone: () -> Boolean) {
        val end = SystemClock.uptimeMillis() + patience
        while (!isDone()) {
            if (SystemClock.uptimeMillis() > end) throw Lost(problem)
            SystemClock.sleep(200)
        }
    }

    // Doing

    /** The keyboard moves the page when it comes up, so the next step waits for it. */
    private fun tap(name: String) {
        val thing = reach(name)
        column = null
        touch = Touch(thing.middle, automation.takeScreenshot())
        device.click(thing.middle.x, thing.middle.y)
        if (!thing.node.isEditable) return
        val end = SystemClock.uptimeMillis() + REST
        while (keyboardTop() == null && SystemClock.uptimeMillis() < end) SystemClock.sleep(200)
    }

    /**
     * A phone that is busy takes a short touch for a long one now and then. Somebody who sees nothing
     * come of it touches once more. The journal says so, because it could also be our fault.
     */
    private fun touchAgain(): Boolean {
        val last = touch ?: return false
        touch = null
        if (!looksSame(last.before, automation.takeScreenshot())) return false
        remark = "the last touch had to be repeated"
        device.click(last.place.x, last.place.y)
        return true
    }

    private fun keyboardTop(): Int? =
        automation.windows.firstOrNull { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }
            ?.let { window -> Rect().also(window::getBoundsInScreen).top }

    /** Goes to the home screen. The app hears of it a moment later. */
    private fun leave() {
        device.pressHome()
        SystemClock.sleep(1_000)
    }

    private fun write(text: String) {
        val arguments = Bundle()
        arguments.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
        // A keyboard that is still coming up writes the old text once more.
        waitFor("Nothing takes text") {
            val field = automation.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
            val isDone = field?.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, arguments) == true
            SystemClock.sleep(700)
            isDone && field.refresh() && field.holds(text)
        }
        awaitRestOfKeyboard()
    }

    /**
     * The keyboard of a busy phone can come up seconds after its field was touched. It pushes the buttons
     * up, and a finger that was on its way to one of them would then press a key. Some phones show none.
     */
    private fun awaitRestOfKeyboard() {
        val end = SystemClock.uptimeMillis() + PATIENCE / 3
        var last: Int? = null
        while (SystemClock.uptimeMillis() < end) {
            val top = keyboardTop()
            if (top != null && top == last) return
            last = top
            SystemClock.sleep(200)
        }
    }

    /** Waits until the field that has the focus and the keyboard are there, one above the other. */
    private fun awaitKeyboard() {
        var top: Int? = null
        waitFor("There is no keyboard") { keyboardTop().also { top = it } != null }
        waitFor("No field has the focus") { focused() != null }
        waitFor("The keyboard at $top covers the field") {
            val field = focused()?.let { node -> Rect().also(node::getBoundsInScreen) }
            field != null && field.bottom <= (keyboardTop() ?: 0)
        }
    }

    /** Also in a window that belongs to no app, where [UiAutomation.findFocus] does not always look. */
    private fun focused(): AccessibilityNodeInfo? {
        var found: AccessibilityNodeInfo? = null
        everything { node, _ -> if (node.isEditable && node.isFocused) found = node }
        return found
    }

    /** The keys go where the system sends them, and not to the field that a screen reader finds. */
    private fun type(text: String) {
        awaitKeyboard()
        shell("input text ${text.replace(" ", "%s")}")
        waitFor("“$text” did not arrive, but “${focused()?.text}”") { focused()?.holds(text) == true }
    }

    /** An empty field answers with its hint, and a secret only with dots. */
    private fun AccessibilityNodeInfo.holds(wanted: String): Boolean {
        val said = text?.toString().orEmpty()
        if (isShowingHintText || said == hintText?.toString()) return false
        return if (isPassword) said.length == wanted.length else said == wanted
    }

    /** Moves the finger by a part of the height of the screen, away from [start] or where only the page answers. */
    private fun drag(part: Double, start: Point? = null) {
        val height = device.displayHeight
        val keyboard = keyboardTop()
        // A field would take the finger for its cursor, but not next to it.
        val field =
            keyboard?.let { automation.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) }
                ?.let { node -> Rect().also(node::getBoundsInScreen).left - 12 }
        val x = start?.x ?: field?.coerceAtLeast(8) ?: column ?: (device.displayWidth / 2)
        // There can also be a bar with buttons above the keyboard.
        val end = keyboard?.let { it - height / 6 } ?: (height * 0.65).toInt()
        val from = start?.y ?: if (part < 0) end else maxOf(end - (part * height).toInt(), height / 6)
        // At the edges the finger belongs to the system.
        val to = (from + (part * height).toInt()).coerceIn(height / 12, height * 11 / 12)
        device.swipe(x, from, x, to, 30)
    }

    private fun ask(path: String): String {
        val address = companion ?: throw Lost("There is no companion")
        val connection = URL(address + Uri.encode(path, "/")).openConnection() as HttpURLConnection
        connection.readTimeout = PATIENCE.toInt()
        val isFine = connection.responseCode == 200
        val stream = if (isFine) connection.inputStream else connection.errorStream
        val text = stream?.bufferedReader()?.readText().orEmpty()
        if (!isFine) throw Lost("The companion: $text")
        return text
    }

    // Pictures

    /** Takes a picture once the screen has come to rest, and writes down what a screen reader finds. */
    fun shoot(name: String) {
        awaitPage()
        var last = automation.takeScreenshot()
        val end = SystemClock.uptimeMillis() + 4_000
        while (SystemClock.uptimeMillis() < end) {
            SystemClock.sleep(200)
            val next = automation.takeScreenshot()
            val isStill = looksSame(last, next)
            last = next
            if (isStill) break
        }
        output.resolve("$name.png").outputStream().use {
            last.compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        output.resolve("$name.txt").bufferedWriter().use { file ->
            everything { node, depth ->
                val said = node.said()
                if (said.isNotEmpty() || node.isClickable) {
                    val frame = Rect().also(node::getBoundsInScreen).toShortString()
                    val kind = node.className?.toString()?.substringAfterLast('.')
                    file.appendLine("${"  ".repeat(depth)}$kind $frame $said")
                }
            }
        }
    }

    /**
     * Waits until what the last touch has opened shows. A screen reader finds a page a second or two
     * before an emulator has drawn it, and all that time the page before it is at rest, with the
     * button that was touched in another color. A small change may be all there is, so it is taken
     * for that after a while.
     */
    private fun awaitPage() {
        val old = touch?.before ?: return
        val start = SystemClock.uptimeMillis()
        while (true) {
            val changed = changeOf(old, automation.takeScreenshot())
            val waited = SystemClock.uptimeMillis() - start
            val isLost = changed < STILL
            if (changed > 25 || waited > (if (isLost) PATIENCE / 3 else 2_500)) {
                if (!isLost) touch = null
                return
            }
            SystemClock.sleep(200)
        }
    }

    /** An orb that breathes changes a few points, a page that moves changes most of them. */
    private fun looksSame(a: Bitmap, b: Bitmap): Boolean = changeOf(a, b) < STILL

    /** How much of the screen looks different, in percent. */
    private fun changeOf(a: Bitmap, b: Bitmap): Int {
        if (a.width != b.width || a.height != b.height) return 100
        val (before, after) = listOf(a, b).map { picture ->
            val small = Bitmap.createScaledBitmap(picture.copy(Bitmap.Config.ARGB_8888, false), 60, 120, true)
            IntArray(60 * 120).also { small.getPixels(it, 0, 60, 0, 0, 60, 120) }
        }
        val changed = before.indices.count { index ->
            // Green is the channel that is closest to brightness.
            abs((before[index] shr 8 and 0xff) - (after[index] shr 8 and 0xff)) > 12
        }
        return changed * 100 / before.size
    }
}
