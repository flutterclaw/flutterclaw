package ai.flutterclaw.fc_native.sandbox

/** What the sandbox needs from the phone. */
internal class SandboxHost(
    val proot: PRoot,
    val image: SystemImage?,
    /** Servers of the network in use, so that a VPN and private names work inside as well. */
    val dnsServers: () -> List<String>,
    /** What commands may see of the app. */
    val shared: SharedDirectories,
    val environment: InstallEnvironment = InstallEnvironment(),
)
