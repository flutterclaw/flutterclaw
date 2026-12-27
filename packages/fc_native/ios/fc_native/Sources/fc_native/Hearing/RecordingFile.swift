import Foundation

/// The system opens a sound file only when its name ends with what is in it, and never an Ogg file.
/// Those that agents get are named by whoever sent them.
enum RecordingFile {
  /// A copy that the system can open. Nil for a kind of file it does not know. The caller removes it.
  static func copy(of file: URL) -> URL? {
    guard let content = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
    let name = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    do {
      if let ending = ending(of: content) {
        let copy = name.appendingPathExtension(ending)
        try FileManager.default.copyItem(at: file, to: copy)
        return copy
      }
      guard let sound = OggOpus(content) else { return nil }
      let copy = name.appendingPathExtension("caf")
      try OpusFile.data(sound).write(to: copy)
      return copy
    } catch {
      return nil
    }
  }

  static func ending(of content: Data) -> String? {
    let head = [UInt8](content.prefix(12))
    func has(_ word: String, at place: Int = 0) -> Bool {
      head.dropFirst(place).starts(with: word.utf8)
    }
    if has("ftyp", at: 4) { return "m4a" }
    if has("RIFF"), has("WAVE", at: 8) { return "wav" }
    if has("caff") { return "caf" }
    if has("fLaC") { return "flac" }
    if has("#!AMR") { return "amr" }
    if has("ID3") { return "mp3" }
    guard head.count > 1, head[0] == 0xFF else { return nil }
    // Both begin with twelve bits that are set. AAC has no layer, MP3 always has one.
    if head[1] & 0xF6 == 0xF0 { return "aac" }
    return head[1] & 0xE0 == 0xE0 && head[1] & 0x06 != 0 ? "mp3" : nil
  }
}
