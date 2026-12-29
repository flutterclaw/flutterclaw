import Foundation

/// The microphone and the loudspeaker of one call. What is played is taken out of what is heard.
@MainActor
protocol LineSound: AnyObject {
  /// What the microphone hears, in the format of the contract.
  var onHeard: ((Data) -> Void)? { get set }

  /// Everything given to `play` was heard.
  var onQuiet: (() -> Void)? { get set }

  /// It does not work any more.
  var onBroken: ((String) -> Void)? { get set }

  func start() throws

  func play(_ pcm: Data)

  /// Forgets what waits to be heard.
  func hush()

  func stop()
}
