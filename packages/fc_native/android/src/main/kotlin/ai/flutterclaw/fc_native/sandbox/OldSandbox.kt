package ai.flutterclaw.fc_native.sandbox

import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS

/**
 * The sandbox of FlutterClaw 1, which lies in [directory]. Its system cannot be used any more, but
 * what the user kept in the home directory moves to the new one.
 */
internal class OldSandbox(private val directory: File) {
    private val home = File(directory, "rootfs/root")
    private val hasHome get() = Files.isDirectory(home.toPath(), NOFOLLOW_LINKS)

    /** Fails without changing anything, so another attempt can follow. */
    fun moveHome(scratch: Scratch) {
        if (hasHome) scratch.adoptHome(home, "flutterclaw-1")
    }

    /** Frees the space, once the new sandbox works. Does nothing while the home is still here. */
    fun delete() {
        if (!hasHome) SandboxFiles.deleteTree(directory.toPath())
    }
}
