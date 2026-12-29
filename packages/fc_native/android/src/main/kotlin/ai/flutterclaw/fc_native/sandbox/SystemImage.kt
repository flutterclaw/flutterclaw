package ai.flutterclaw.fc_native.sandbox

/**
 * The Linux system of the sandbox: the official Alpine root file system and what is added to it
 * from Alpine's repository, whose packages `apk` checks against the keys in the root file system.
 */
internal class SystemImage(
    /** Changes with the archive and with [PACKAGES]. */
    val version: String,
    val archive: RemoteFile,
    /**
     * What the packages add to the size of [archive], with those that `apk` adds by itself such as
     * `python3-pycache-pyc0`. Measured when the version was chosen.
     */
    private val packagesSize: Long,
) {
    val downloadSize get() = archive.size + packagesSize

    companion object {
        private const val ALPINE = "3.25.1"
        private const val REVISION = 1

        /**
         * What agents expect of a computer. The GNU tools replace those of BusyBox where scripts
         * use options it does not have, such as `grep --exclude-dir` and `find -printf`.
         */
        val PACKAGES = listOf(
            "bash", "coreutils", "findutils", "grep", "sed", "gawk", "diffutils", "tar", "gzip",
            "xz", "unzip", "curl", "ca-certificates", "git", "ripgrep", "python3", "jq",
            "procps-ng", "tzdata",
        )

        /** Room for the system, the archive and what a first session is likely to add. */
        const val NEEDED_SPACE = 300L * 1024 * 1024

        /** For the first of [abis] that Alpine is built for, or null. */
        fun forAbis(abis: List<String>): SystemImage? = abis.firstNotNullOfOrNull { abi ->
            when (abi) {
                "arm64-v8a" -> image(
                    "aarch64",
                    4_048_131,
                    "ec3045bc27d4fdb0a6f4405f7f8a71058477832225c03f853f062e949d442964",
                    27_131_055,
                )
                "armeabi-v7a" -> image(
                    "armv7",
                    3_198_979,
                    "8613f913a130001b88e2477f6c032da5c170eb7854aff9a5f3e25c6225235469",
                    25_318_389,
                )
                "x86_64" -> image(
                    "x86_64",
                    3_722_961,
                    "b1382140c8e6c1b83d2aa7a1e2f1ea96d049110e9e75f79ea64af63ec0fa5a53",
                    27_185_674,
                )
                else -> null
            }
        }

        private fun image(architecture: String, size: Long, sha256: String, packagesSize: Long) =
            SystemImage(
                "$ALPINE-r$REVISION",
                RemoteFile(
                    "https://dl-cdn.alpinelinux.org/alpine/v${ALPINE.substringBeforeLast('.')}" +
                        "/releases/$architecture/alpine-minirootfs-$ALPINE-$architecture.tar.gz",
                    size,
                    sha256,
                ),
                packagesSize,
            )
    }
}
