import AVFoundation

enum Torch {
  /// Needs no permission: the camera takes no picture. iOS turns the light off when the app leaves
  /// the screen.
  static func set(_ isOn: Bool) throws {
    guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else {
      throw NativeError(code: "unsupported", message: "This device has no light", details: nil)
    }
    guard device.isTorchAvailable || !isOn else {
      throw NativeError(
        code: "failed", message: "The light is off until the phone is cooler", details: nil)
    }
    try device.lockForConfiguration()
    defer { device.unlockForConfiguration() }
    device.torchMode = isOn ? .on : .off
  }
}
