package ai.flutterclaw.fc_design

import android.R.color as C
import android.content.Context
import android.os.Build
import androidx.annotation.RequiresApi

/** Reads the colors of the wallpaper under the names that `wallpaper_scheme.dart` looks up. */
internal object WallpaperColors {
    /** Tones of the three accents. Android numbers them backward: 600 is tone 40. */
    @RequiresApi(Build.VERSION_CODES.S)
    fun accents(context: Context): Map<String, Int> = accents.mapValues { context.getColor(it.value) }

    /** Finished roles, which follow the contrast of the system. */
    @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    fun roles(context: Context): Map<String, Int> =
        buildMap {
            for ((role, ids) in roles) {
                put("${role}_light", context.getColor(ids.first))
                put("${role}_dark", context.getColor(ids.second))
            }
        }

    @get:RequiresApi(Build.VERSION_CODES.S)
    private val accents by lazy {
        mapOf(
            "accent1_0" to C.system_accent1_0,
            "accent1_100" to C.system_accent1_100,
            "accent1_200" to C.system_accent1_200,
            "accent1_500" to C.system_accent1_500,
            "accent1_600" to C.system_accent1_600,
            "accent1_700" to C.system_accent1_700,
            "accent1_800" to C.system_accent1_800,
            "accent1_900" to C.system_accent1_900,
            "accent2_0" to C.system_accent2_0,
            "accent2_100" to C.system_accent2_100,
            "accent2_200" to C.system_accent2_200,
            "accent2_500" to C.system_accent2_500,
            "accent2_600" to C.system_accent2_600,
            "accent2_700" to C.system_accent2_700,
            "accent2_800" to C.system_accent2_800,
            "accent2_900" to C.system_accent2_900,
            "accent3_0" to C.system_accent3_0,
            "accent3_100" to C.system_accent3_100,
            "accent3_200" to C.system_accent3_200,
            "accent3_500" to C.system_accent3_500,
            "accent3_600" to C.system_accent3_600,
            "accent3_700" to C.system_accent3_700,
            "accent3_800" to C.system_accent3_800,
            "accent3_900" to C.system_accent3_900,
        )
    }

    @get:RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private val roles by lazy {
        mapOf(
            "primary" to (C.system_primary_light to C.system_primary_dark),
            "on_primary" to (C.system_on_primary_light to C.system_on_primary_dark),
            "primary_container" to
                (C.system_primary_container_light to C.system_primary_container_dark),
            "on_primary_container" to
                (C.system_on_primary_container_light to C.system_on_primary_container_dark),
            "secondary" to (C.system_secondary_light to C.system_secondary_dark),
            "on_secondary" to (C.system_on_secondary_light to C.system_on_secondary_dark),
            "secondary_container" to
                (C.system_secondary_container_light to C.system_secondary_container_dark),
            "on_secondary_container" to
                (C.system_on_secondary_container_light to C.system_on_secondary_container_dark),
            "tertiary" to (C.system_tertiary_light to C.system_tertiary_dark),
            "on_tertiary" to (C.system_on_tertiary_light to C.system_on_tertiary_dark),
            "tertiary_container" to
                (C.system_tertiary_container_light to C.system_tertiary_container_dark),
            "on_tertiary_container" to
                (C.system_on_tertiary_container_light to C.system_on_tertiary_container_dark),
            "error" to (C.system_error_light to C.system_error_dark),
            "on_error" to (C.system_on_error_light to C.system_on_error_dark),
            "error_container" to (C.system_error_container_light to C.system_error_container_dark),
            "on_error_container" to
                (C.system_on_error_container_light to C.system_on_error_container_dark),
            "surface" to (C.system_surface_light to C.system_surface_dark),
            "on_surface" to (C.system_on_surface_light to C.system_on_surface_dark),
            "on_surface_variant" to
                (C.system_on_surface_variant_light to C.system_on_surface_variant_dark),
            "surface_dim" to (C.system_surface_dim_light to C.system_surface_dim_dark),
            "surface_bright" to (C.system_surface_bright_light to C.system_surface_bright_dark),
            "surface_container_lowest" to
                (C.system_surface_container_lowest_light to C.system_surface_container_lowest_dark),
            "surface_container_low" to
                (C.system_surface_container_low_light to C.system_surface_container_low_dark),
            "surface_container" to
                (C.system_surface_container_light to C.system_surface_container_dark),
            "surface_container_high" to
                (C.system_surface_container_high_light to C.system_surface_container_high_dark),
            "surface_container_highest" to
                (C.system_surface_container_highest_light to C.system_surface_container_highest_dark),
            "outline" to (C.system_outline_light to C.system_outline_dark),
            "outline_variant" to (C.system_outline_variant_light to C.system_outline_variant_dark),
        )
    }
}
