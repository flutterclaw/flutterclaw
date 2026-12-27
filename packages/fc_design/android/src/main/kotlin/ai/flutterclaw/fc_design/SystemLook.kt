package ai.flutterclaw.fc_design

import android.app.UiModeManager
import android.content.ComponentCallbacks
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import androidx.annotation.RequiresApi

/**
 * The colors that Android makes from the wallpaper, and the contrast the user has chosen.
 *
 * [onChange] gets the same map as [read] returns, on the main thread, and only when something in it is
 * different from what was handed out last.
 */
internal class SystemLook(
    private val context: Context,
    private val onChange: (Map<String, Any>) -> Unit,
) : ComponentCallbacks {
    private var last: Map<String, Any>? = null
    private var contrast: ContrastListener? = null

    /** Call on the main thread. */
    fun start() {
        // A new wallpaper arrives as a change of the configuration.
        context.registerComponentCallbacks(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            contrast = ContrastListener(context, ::check).also { it.start() }
        }
    }

    fun stop() {
        context.unregisterComponentCallbacks(this)
        contrast?.stop()
        contrast = null
    }

    fun read(): Map<String, Any> =
        buildMap<String, Any> {
            put("contrast", contrast?.value ?: 0.0)
            put("wallpaper", wallpaper())
        }.also { last = it }

    private fun wallpaper(): Map<String, Int> =
        when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE ->
                WallpaperColors.accents(context) + WallpaperColors.roles(context)
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> WallpaperColors.accents(context)
            else -> emptyMap()
        }

    private fun check() {
        val before = last
        val now = read()
        if (before != null && now != before) onChange(now)
    }

    override fun onConfigurationChanged(newConfig: Configuration) = check()

    @Deprecated("Part of ComponentCallbacks")
    override fun onLowMemory() = Unit
}

/** Settings, Display, Color contrast. Apart, because its types do not exist on older phones. */
@RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
private class ContrastListener(private val context: Context, private val onChange: () -> Unit) {
    private val manager = context.getSystemService(UiModeManager::class.java)
    private val listener = UiModeManager.ContrastChangeListener { onChange() }

    /** From -1 to 1. 0 is the default, 0.5 is medium and 1 is high. */
    val value: Double get() = manager.contrast.toDouble()

    fun start() = manager.addContrastChangeListener(context.mainExecutor, listener)

    fun stop() = manager.removeContrastChangeListener(listener)
}
