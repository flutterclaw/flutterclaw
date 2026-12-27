import AVFAudio

enum SpeechRate {
  /// How many times faster than the default rate the maximum is.
  private static var fastest: Double { 4 }

  /// The rate of the system that sounds as fast as `speed` says, as a factor of the normal speed.
  ///
  /// The scale of the system goes from 0 to 1 with the normal speed at 0.5, but it is not a factor:
  /// Apple does not say what it means. Measured by the developers of Chromium (tts_mac.mm) with a
  /// long text, the maximum needs a quarter of the time of the default, so 1 is four times as fast
  /// and not twice. Between the two the rate rises evenly with the factor: 1.5 is 0.58, 2 is 0.67
  /// and 3 is 0.83. Below the normal speed the scale begins at 0, and half the speed is half the
  /// rate.
  static func of(speed: Double) -> Float {
    let normal = Double(AVSpeechUtteranceDefaultSpeechRate)
    let maximum = Double(AVSpeechUtteranceMaximumSpeechRate)
    let factor = min(max(speed, 0.25), 3)
    guard factor > 1 else { return Float(normal * factor) }
    return Float(normal + (maximum - normal) * (factor - 1) / (fastest - 1))
  }
}
