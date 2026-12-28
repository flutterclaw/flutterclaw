package ai.flutterclaw.fc_native.sandbox

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.SandboxMount
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.Path

/**
 * The directories of the app that commands may see: those at least two levels below one of
 * [roots]. The level right below holds the database and the settings next to the workspaces.
 */
internal class SharedDirectories(roots: List<File>) {
    private class Root(val given: Path, val real: Path)

    private val roots = roots.map { Root(it.toPath().toAbsolutePath().normalize(), it.canonicalFile.toPath()) }

    /** Checks both sides of [mount]. */
    fun open(mount: SandboxMount): GuestMount {
        val directory = find(mount.hostPath)
        val guest = File(mount.guestPath).normalize().path
        // PRoot separates the two paths with a colon and has no way to escape one.
        val isPossible = ':' !in mount.hostPath && ':' !in guest && guest.startsWith("/") && guest != "/" &&
            guest !in OWN && RESERVED.none { guest == it || guest.startsWith("$it/") }
        if (directory == null || !isPossible) {
            throw NativeError("failed", "Cannot show ${mount.hostPath} as ${mount.guestPath}")
        }
        return GuestMount(directory, guest)
    }

    /**
     * The real place of [path], or null if commands must not see it.
     *
     * A command can replace a directory that it sees by a link to any other. The path would then
     * still look right, so nothing below the root may be a link.
     */
    fun find(path: String): File? {
        val wanted = File(path).toPath().toAbsolutePath().normalize()
        for (root in roots) {
            val base = listOf(root.given, root.real).firstOrNull(wanted::startsWith) ?: continue
            if (wanted.nameCount - base.nameCount < 2) return null
            val place = root.real.resolve(base.relativize(wanted))
            return place.toFile().takeIf { isRealDirectory(place) }
        }
        return null
    }

    private fun isRealDirectory(place: Path) = try {
        place.toRealPath() == place && Files.isDirectory(place)
    } catch (_: IOException) {
        false  // It does not exist.
    }

    private companion object {
        val RESERVED = listOf("/dev", "/proc", "/sys")

        /** Something is shown there already, see [OwnPlaces]. */
        val OWN = listOf(Guest.HOME, Guest.TEMPORARY)
    }
}
