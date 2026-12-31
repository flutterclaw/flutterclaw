import Flutter

/// Connects one engine to `FcNative`.
public final class FcNativePlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = FcNativePlugin()
    // Published, because the engine only tells published plugins that it ends.
    registrar.publish(plugin)
    let messenger = registrar.messenger()
    nonisolated(unsafe) let main = messenger
    MainActor.assumeIsolated {
      let native = FcNative.shared
      SystemHostApiSetup.setUp(binaryMessenger: main, api: SystemApi(native))
      NoticesHostApiSetup.setUp(binaryMessenger: main, api: NoticesApi(native))
      DeviceHostApiSetup.setUp(binaryMessenger: main, api: DeviceApi())
      PapersHostApiSetup.setUp(binaryMessenger: main, api: PapersApi(native.papers))
      LockHostApiSetup.setUp(binaryMessenger: main, api: LockApi(native))
      HearingHostApiSetup.setUp(binaryMessenger: main, api: HearingApi(native.hearing))
      VoiceHostApiSetup.setUp(binaryMessenger: main, api: VoiceApi(native.speaker))
      LineHostApiSetup.setUp(binaryMessenger: main, api: LineApi(native.line))
      BuiltInHostApiSetup.setUp(binaryMessenger: main, api: BuiltInApi(native.builtIn))
      PlayingHostApiSetup.setUp(binaryMessenger: main, api: PlayingApi(native.playing))
      SpeechFileHostApiSetup.setUp(binaryMessenger: main, api: SpeechFiles())
      PlacesHostApiSetup.setUp(binaryMessenger: main, api: PlacesApi(native.places))
      SandboxHostApiSetup.setUp(binaryMessenger: main, api: SandboxApi(native.sandbox))
      native.didStartDart(plugin)
    }
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    onMain { FcNative.shared.didStopDart(self) }
  }
}
