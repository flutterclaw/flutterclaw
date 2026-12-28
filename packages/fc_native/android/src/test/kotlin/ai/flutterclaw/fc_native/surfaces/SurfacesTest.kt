package ai.flutterclaw.fc_native.surfaces

import ai.flutterclaw.fc_native.Launched
import ai.flutterclaw.fc_native.NativeLaunchKind
import ai.flutterclaw.fc_native.NativeShortcut
import ai.flutterclaw.fc_native.NativeTint
import ai.flutterclaw.fc_native.NativeWidgetState
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.R
import ai.flutterclaw.fc_native.core.Settings
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.content.pm.ShortcutManager
import android.graphics.Color
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import androidx.core.content.edit
import androidx.core.graphics.drawable.IconCompat
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Robolectric.buildService
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SurfacesTest : PhoneTest() {
    private val orb = listOf(0xFF7FB2FF, 0xFF6A4BE0, 0xFF2A1466)
    private val state = NativeWidgetState(
        title = "Lola waits for you",
        line = "Send the mail to Ana?",
        waiting = 2,
        nextRoutine = "Weather",
        nextRoutineAtMillis = System.currentTimeMillis() + 60_000,
        askLabel = "Preguntar",
        talkLabel = "Hablar",
        orbColors = orb,
        accent = NativeTint(0xFF112233, 0xFFDDEEFF),
        attention = NativeTint(0xFF993300, 0xFFFFCC99),
    )

    private fun show(state: NativeWidgetState?, layout: Int = R.layout.fc_widget_wide): View =
        native.widget.layout(layout, state).apply(application, FrameLayout(application))

    private fun View.text(id: Int) = findViewById<TextView>(id).text.toString()

    @Test
    @Config(sdk = [26, 31, 36])
    fun `the widget says what waits and what comes next`() {
        val view = show(state)
        assertEquals("Lola waits for you", view.text(R.id.fc_widget_title))
        assertEquals("2", view.text(R.id.fc_widget_waiting))
        assertEquals("Preguntar", view.text(R.id.fc_widget_ask_label))
        assertTrue(view.text(R.id.fc_widget_next_text).endsWith("Weather"))
        assertEquals(0xFF993300.toInt(), view.findViewById<TextView>(R.id.fc_widget_waiting).currentTextColor)

        val quiet = show(state.copy(waiting = 0, nextRoutine = null, line = ""), R.layout.fc_widget_small)
        for (id in listOf(R.id.fc_widget_waiting, R.id.fc_widget_next, R.id.fc_widget_line)) {
            assertEquals(View.GONE, quiet.findViewById<View>(id).visibility)
        }
    }

    @Test
    fun `before Dart ever ran it has words of its own`() {
        assertEquals("Your agent", show(null).text(R.id.fc_widget_title))
    }

    @Test
    fun `its buttons lead to their places`() {
        val events = listen(native.events.events)
        show(state).findViewById<View>(R.id.fc_widget_talk).performClick()
        native.launches.open(shadow.nextStartedActivity)
        assertEquals(NativeLaunchKind.TALK, native.launches.take()?.kind)
        show(state).findViewById<View>(R.id.fc_widget).performClick()
        native.launches.open(shadow.nextStartedActivity)
        settle()
        assertEquals(listOf(NativeLaunchKind.INBOX), events.heard.filterIsInstance<Launched>().map { it.launch.kind })
    }

    @Test
    fun `the orb is a lit ball on nothing`() {
        val picture = Orb.draw(96, orb.map { it.toInt() }, ring = null)
        assertEquals(0, Color.alpha(picture.getPixel(1, 1)))
        assertEquals(255, Color.alpha(picture.getPixel(48, 48)))
        fun light(x: Int, y: Int) = Color.luminance(picture.getPixel(x, y))
        assertTrue(light(30, 26) > light(74, 74))
    }

    @Test
    @Config(sdk = [33]) // Later versions ask the system, which is not there.
    fun `the tile starts to talk and knows its name`() {
        native.widget.update(state)
        val tile = buildService(TalkTile::class.java).create().get()
        tile.onStartListening()
        assertEquals("Hablar", tile.qsTile?.label)
        tile.onClick()
        native.launches.open(shadow.nextStartedActivity)
        assertEquals(NativeLaunchKind.TALK, native.launches.take()?.kind)
    }

    @Test
    fun `a state that another version of the app wrote is none`() {
        Settings(application).preferences.edit { putString("widget", "{\"title\":\"Lola\"}") }
        assertNull(native.widget.talkLabel)
        val widgets = shadowOf(AppWidgetManager.getInstance(application))
        val id = widgets.createWidget(HomeWidgetProvider::class.java, R.layout.fc_widget_small)
        native.widget.draw(intArrayOf(id))
        assertEquals("Your agent", widgets.getViewFor(id).text(R.id.fc_widget_title))
    }

    @Test
    fun `an agent in the share sheet`() {
        native.shortcuts.set(
            listOf(
                NativeShortcut("a", "Lola", NativeLaunchKind.CHAT, "lola", orb),
                NativeShortcut("b", "Talk to Lola", NativeLaunchKind.TALK, "lola"),
            ),
        )
        val ids = application.getSystemService(ShortcutManager::class.java).dynamicShortcuts.map { it.id }
        assertEquals(setOf("agent.lola", "item.b"), ids.toSet())
        assertEquals("lola", native.shortcuts.agentOf("agent.lola"))
        assertNull(native.shortcuts.agentOf("item.b"))
        val launch = assertNotNull(
            application.getSystemService(ShortcutManager::class.java).dynamicShortcuts.first { it.id == "item.b" }.intent,
        )
        native.launches.open(Intent(launch))
        assertEquals(NativeLaunchKind.TALK, native.launches.take()?.kind)
    }

    @Test
    fun `an agent looks as in the app`() {
        assertNull(Icons.agent(null))
        val icon = assertNotNull(Icons.agent(orb))
        // A busy agent does not have it drawn again.
        assertSame(icon, Icons.agent(orb.toList()))
        assertEquals(IconCompat.TYPE_ADAPTIVE_BITMAP, icon.type)
        val picture = assertNotNull(icon.bitmap)
        val center = picture.getPixel(picture.width / 2, picture.height / 2)
        assertEquals(255, Color.alpha(center))
        assertNotEquals(orb.last().toInt(), center)
    }

    @Test
    fun `a new look reaches the conversation`() {
        val manager = application.getSystemService(ShortcutManager::class.java)
        native.shortcuts.ensureAgent("lola", "Lola", orb)
        val before = manager.dynamicShortcuts.single().lastChangedTimestamp
        native.shortcuts.ensureAgent("lola", "Lola", orb)
        assertEquals(orb, orbOf(manager))
        native.shortcuts.ensureAgent("lola", "Lola", orb.reversed())
        assertEquals(orb.reversed(), orbOf(manager))
        assertTrue(before <= manager.dynamicShortcuts.single().lastChangedTimestamp)
    }

    private fun orbOf(manager: ShortcutManager) =
        manager.dynamicShortcuts.single().extras?.getLongArray("orb")?.toList()
}
