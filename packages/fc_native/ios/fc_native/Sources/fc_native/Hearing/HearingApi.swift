import FcEar
import Flutter

/// The contract for recordings. See `Hearing`.
@MainActor
final class HearingApi: @preconcurrency HearingHostApi {
  private let hearing: Hearing

  init(_ hearing: Hearing) {
    self.hearing = hearing
  }

  func transcribe(path: String, language: String?) async -> String? {
    await hearing.transcribe(path, language: language)
  }

  func cancel(path: String) { hearing.cancel(path) }

  func playable(path: String) async -> String? {
    await Task.detached { RecordingFile.copy(of: URL(fileURLWithPath: path))?.path }.value
  }

  func decode(path: String, to: String) async -> Bool {
    await Task.detached {
      PlainSound.write(URL(fileURLWithPath: path), to: URL(fileURLWithPath: to))
    }.value
  }

  func engine() -> Int64? { Int64(Int(bitPattern: fc_ear_functions())) }

  func languages() async -> HeardLanguages {
    await Hearing.languages()
  }
}
