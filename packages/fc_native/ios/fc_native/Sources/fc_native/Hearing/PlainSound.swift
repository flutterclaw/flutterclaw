import AVFAudio

/// Recordings as TinyASR listens to them: 16000 samples per second for one ear, 16 bits.
enum PlainSound {
  private static let rate = 16_000.0
  private static let piece: AVAudioFrameCount = 32_768

  /// False for a kind of file that the system does not know.
  static func write(_ recording: URL, to target: URL) -> Bool {
    guard let copy = RecordingFile.copy(of: recording) else { return false }
    defer { try? FileManager.default.removeItem(at: copy) }
    do {
      let source = try AVAudioFile(forReading: copy)
      guard FileManager.default.createFile(atPath: target.path, contents: nil) else { return false }
      let file = try FileHandle(forWritingTo: target)
      defer { try? file.close() }
      return try convert(source, into: file)
    } catch {
      Log.system.info("A recording could not be decoded: \((error as NSError).code)")
      return false
    }
  }

  private static func convert(_ source: AVAudioFile, into file: FileHandle) throws -> Bool {
    let from = source.processingFormat
    guard
      let to = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true),
      let converter = AVAudioConverter(from: from, to: to),
      let read = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: piece),
      let written = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: piece)
    else { return false }
    // The block runs before `convert` returns, and on this thread.
    nonisolated(unsafe) var problem: (any Error)?
    while true {
      var failure: NSError?
      let status = converter.convert(to: written, error: &failure) { _, status in
        guard source.framePosition < source.length else {
          status.pointee = .endOfStream
          return nil
        }
        do {
          try source.read(into: read)
        } catch {
          problem = error
        }
        guard problem == nil, read.frameLength > 0 else {
          status.pointee = .endOfStream
          return nil
        }
        status.pointee = .haveData
        return read
      }
      if let error = problem ?? failure { throw error }
      if written.frameLength > 0, let samples = written.int16ChannelData {
        let size = Int(written.frameLength) * MemoryLayout<Int16>.size
        try file.write(contentsOf: Data(bytes: samples[0], count: size))
      }
      switch status {
      case .haveData: continue
      case .endOfStream, .inputRanDry: return true
      default: return false
      }
    }
  }
}
