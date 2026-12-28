package ai.flutterclaw.fc_native.sandbox

import java.io.File
import java.nio.file.Files

/** What to execute, with an environment that holds nothing of the app's own. */
internal class GuestCommandLine(val argv: List<String>, val environment: Map<String, String>)

/** A directory of the phone and where commands see it. Both are absolute. */
internal data class GuestMount(val host: File, val guest: String)

/** The two files of PRoot, which must lie where the system lets an app execute files. */
internal class PRoot(val executable: File, val loader: File) {
    val isAvailable get() = executable.canExecute() && loader.exists()
}

/** Turns commands into calls of PRoot. */
internal class Guest(
    private val proot: PRoot,
    private val root: File,
    private val scratch: Scratch,
    private val hostRoot: File = File("/"),
) {
    /** A script for bash. One that is too long for an argument is in [file] instead of [text]. */
    class Script(val text: String, val isLogin: Boolean, val file: File? = null)

    fun command(
        script: Script,
        own: OwnPlaces,
        workingDirectory: String?,
        environment: Map<String, String>,
        mounts: List<GuestMount>,
        hasInput: Boolean,
    ): GuestCommandLine {
        val flags = if (script.isLogin) "-lc" else "-c"
        val bash = when {
            script.file == null -> listOf(BASH, flags, script.text)
            script.isLogin -> listOf(BASH, "-l", LONG_SCRIPT)
            else -> listOf(BASH, LONG_SCRIPT)
        }
        val visible = if (script.file == null) mounts else mounts + GuestMount(script.file, LONG_SCRIPT)
        return wrap(bash, own, workingDirectory, mapOf("TERM" to "dumb") + environment, visible, hasInput)
    }

    /**
     * Runs [arguments] without bash, which a new system does not have yet. Nobody owns this, so it
     * sees the empty home and `/tmp` of the system itself.
     */
    fun bare(arguments: List<String>, environment: Map<String, String> = emptyMap()) =
        wrap(arguments, null, "/", environment, emptyList(), hasInput = false)

    private fun wrap(
        arguments: List<String>,
        own: OwnPlaces?,
        workingDirectory: String?,
        environment: Map<String, String>,
        mounts: List<GuestMount>,
        hasInput: Boolean,
    ): GuestCommandLine {
        val argv = buildList {
            add(proot.executable.path)
            // Files look as if they belonged to root, and root is who runs them.
            add("-0")
            // Android does not let apps create hard links; apk and git need them.
            add("--link2symlink")
            add("--sysvipc")
            add("-r")
            add(root.path)
            for (path in listOf("/proc", "/sys")) bind(File(path), path)
            for (name in DEVICES) {
                if (File(hostRoot, "dev/$name").exists()) bind(File("/dev/$name"), "/dev/$name")
            }
            for (name in ProcFiles.CONTENTS.keys) {
                // Android hides these from apps, and many programs give up without them.
                if (!File(hostRoot, "proc/$name").canRead()) bind(scratch.procFile(name), "/proc/$name")
            }
            if (own != null) {
                bind(own.home, HOME)
                bind(own.temporary, TEMPORARY)
                bind(own.sharedMemory, "/dev/shm")
            }
            bind(scratch.resolvers, RESOLVERS)
            for (mount in mounts) bind(mount.host, mount.guest)
            add("-w")
            add("/")
            add("/bin/sh")
            add("-c")
            add(WRAPPER)
            add("sandbox")
            add(workingDirectory ?: HOME)
            add(if (hasInput) "" else "/dev/null")
            addAll(arguments)
        }
        val all = linkedMapOf(
            "HOME" to HOME,
            "USER" to "root",
            "LOGNAME" to "root",
            "SHELL" to BASH,
            "PATH" to "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
            "LANG" to "C.UTF-8",
            "TMPDIR" to TEMPORARY,
        )
        all += environment
        all["PROOT_LOADER"] = proot.loader.path
        all["PROOT_TMP_DIR"] = scratch.temporary.path
        return GuestCommandLine(argv, all)
    }

    private fun MutableList<String>.bind(host: File, guest: String) {
        add("-b")
        add("${host.path}:$guest")
    }

    companion object {
        const val HOME = "/root"
        const val TEMPORARY = "/tmp"
        const val BASH = "/bin/bash"

        /** `cd` failed, the code that shells use for a command that cannot be executed. */
        const val NO_DIRECTORY = 126

        /**
         * Reports the exit code on descriptor 3, which the command itself does not get. The
         * arguments are the directory, the file to read from if there is no input, and the
         * command. An empty pipe would do as well for most programs, but `rg` and others search
         * their input instead of the directory when it is a pipe.
         */
        private val WRAPPER = """
            cd -- "$1" || { echo $NO_DIRECTORY >&3; exit $NO_DIRECTORY; }
            [ -z "$2" ] || exec < "$2"
            shift 2
            umask 022
            unset PROOT_LOADER PROOT_TMP_DIR OLDPWD
            "$@" 3>&-
            code=$?
            echo ${'$'}code >&3
            exit ${'$'}code
        """.trimIndent()

        private const val RESOLVERS = "/etc/resolv.conf"
        private const val LONG_SCRIPT = "/run/command.sh"

        /**
         * The devices that programs expect. Never all of `/dev`: through `/dev/binder` a command
         * could speak to Android as the app, and answer the questions meant for the user.
         */
        private val DEVICES = listOf("null", "zero", "full", "random", "urandom", "tty", "ptmx", "pts")

        /** Bash needs these for `<(command)`. */
        private val DEVICE_LINKS = mapOf(
            "fd" to "/proc/self/fd",
            "stdin" to "/proc/self/fd/0",
            "stdout" to "/proc/self/fd/1",
            "stderr" to "/proc/self/fd/2",
        )

        /**
         * Gives a new system a place for everything that it is going to be shown. PRoot makes up
         * missing ones, but not for devices, and takes them away while other commands still run.
         */
        fun addPlaces(root: File) {
            val devices = File(root, "dev")
            for (name in listOf("pts", "shm")) File(devices, name).mkdirs()
            for (name in DEVICES - "pts") File(devices, name).createNewFile()
            for ((name, target) in DEVICE_LINKS) {
                val link = File(devices, name).toPath()
                Files.deleteIfExists(link)
                Files.createSymbolicLink(link, File(target).toPath())
            }
            for (path in listOf(RESOLVERS, LONG_SCRIPT)) File(root, path).createNewFile()
        }
    }
}
