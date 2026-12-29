package ai.flutterclaw.fc_native.apps

import android.content.Context
import android.content.pm.PackageManager
import android.content.res.AssetManager
import android.content.res.Resources
import java.io.IOException
import org.xmlpull.v1.XmlPullParser
import org.xmlpull.v1.XmlPullParserException

/** With what a page can be started. */
internal class PageFilters {
    val actions = linkedSetOf<String>()
    val addresses = linkedSetOf<String>()
    val types = linkedSetOf<String>()
}

/**
 * What the manifest of an app says about its pages. The system answers only whether a page takes an
 * intent, and not which ones it takes. Every app can read the manifests of the others.
 */
internal object AppManifest {
    private const val ANDROID = "http://schemas.android.com/apk/res/android"

    /** An app in parts has a manifest in each of them. */
    private const val MOST_PARTS = 40

    /** By the names of the pages. Empty when it cannot be read, which nobody promises. */
    fun of(context: Context, packageName: String): Map<String, PageFilters> {
        val app = try {
            context.createPackageContext(packageName, 0)
        } catch (_: PackageManager.NameNotFoundException) {
            return emptyMap()
        } catch (_: SecurityException) {
            return emptyMap()
        }
        val pages = mutableMapOf<String, PageFilters>()
        for (part in 1..MOST_PARTS) readPart(app.assets, part, packageName, textsOf(app.resources), pages)
        return pages
    }

    private fun readPart(
        assets: AssetManager,
        part: Int,
        packageName: String,
        text: (String) -> String,
        pages: MutableMap<String, PageFilters>,
    ) {
        try {
            assets.openXmlResourceParser(part, "AndroidManifest.xml").use { read(it, packageName, text, pages) }
        } catch (_: IOException) {
            // There is no such part.
        } catch (_: XmlPullParserException) {
            // Some apps break theirs on purpose.
        }
    }

    /** Leaves out the manifest of another package, such as the one of Android itself. */
    fun read(
        xml: XmlPullParser,
        packageName: String,
        text: (String) -> String = { it },
        pages: MutableMap<String, PageFilters> = mutableMapOf(),
    ): Map<String, PageFilters> {
        fun value(name: String) = xml.getAttributeValue(ANDROID, name)?.let(text)
        var page: PageFilters? = null
        var isInside = false
        while (xml.next() != XmlPullParser.END_DOCUMENT) {
            if (xml.eventType == XmlPullParser.END_TAG) {
                when (xml.name) {
                    "activity", "activity-alias" -> page = null
                    "intent-filter" -> isInside = false
                }
                continue
            }
            if (xml.eventType != XmlPullParser.START_TAG) continue
            when (xml.name) {
                "manifest" -> if (xml.getAttributeValue(null, "package") != packageName) return pages
                "activity", "activity-alias" -> page = value("name")?.let { name ->
                    pages.getOrPut(fullName(name, packageName), ::PageFilters)
                }
                "intent-filter" -> isInside = true
                "action" -> if (isInside) value("name")?.let { page?.actions?.add(it) }
                "data" -> if (isInside) {
                    value("mimeType")?.let { page?.types?.add(it) }
                    val path = value("path") ?: value("pathPrefix") ?: value("pathPattern")
                    addressOf(value("scheme"), value("host"), path)?.let { page?.addresses?.add(it) }
                }
            }
        }
        return pages
    }

    private fun fullName(name: String, packageName: String) = when {
        name.startsWith(".") -> packageName + name
        '.' in name -> name
        else -> "$packageName.$name"
    }

    /** The parts of one address can stand in several lines, and then each is said alone. */
    private fun addressOf(scheme: String?, host: String?, path: String?) = when {
        host != null -> "${scheme ?: ""}://$host${path ?: ""}"
        scheme != null -> "$scheme:"
        else -> path
    }

    /** A value can be the number of a text in the resources. */
    private fun textsOf(resources: Resources) = { value: String ->
        val number = value.takeIf { it.startsWith("@") }?.drop(1)?.removePrefix("0x")
        val id = number?.toIntOrNull() ?: number?.toIntOrNull(16)
        try {
            if (id == null) value else resources.getString(id)
        } catch (_: Resources.NotFoundException) {
            value
        }
    }
}
