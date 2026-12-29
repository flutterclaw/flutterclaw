import AVFAudio

/// Turns what the microphone delivers into what the contract promises. Used by the thread of the
/// microphone alone.
final class HeardSound: @unchecked Sendable {
  static let rate = 16_000.0

  private let format: AVAudioFormat
  private let converter: AVAudioConverter

  /// Nil for a format that cannot be converted, such as that of a microphone that is not there.
  init?(from source: AVAudioFormat) {
    guard source.sampleRate > 0, source.channelCount > 0,
      let format = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: Self.rate, channels: 1, interleaved: true),
      let converter = AVAudioConverter(from: source, to: format)
    else { return nil }
    // With the echo canceler there can be several channels, and the first one is the voice.
    if source.channelCount > 1 { converter.channelMap = [0] }
    self.format = format
    self.converter = converter
  }

  /// Nil when there is nothing yet: the converter keeps a little until the next piece.
  func pcm(of piece: AVAudioPCMBuffer) -> Data? {
    let expected = Double(piece.frameLength) * Self.rate / piece.format.sampleRate
    let capacity = AVAudioFrameCount(expected.rounded(.up)) + 64
    guard let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
      return nil
    }
    // The block runs before `convert` returns, and on this thread.
    nonisolated(unsafe) let piece = piece
    nonisolated(unsafe) var isTaken = false
    var error: NSError?
    let status = converter.convert(to: result, error: &error) { _, status in
      if isTaken {
        status.pointee = .noDataNow
        return nil
      }
      isTaken = true
      status.pointee = .haveData
      return piece
    }
    guard status != .error, result.frameLength > 0, let samples = result.int16ChannelData else {
      return nil
    }
    return Data(bytes: samples[0], count: Int(result.frameLength) * MemoryLayout<Int16>.size)
  }
}

/// What the agent says, as the audio engine wants it.
enum SpokenSound {
  static let rate = 24_000.0

  static func format() -> AVAudioFormat? {
    AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)
  }

  /// Nil for less than one sample.
  static func buffer(of pcm: Data) -> AVAudioPCMBuffer? {
    let count = pcm.count / MemoryLayout<Int16>.size
    guard count > 0, let format = format(),
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
      let samples = buffer.floatChannelData?[0]
    else { return nil }
    buffer.frameLength = AVAudioFrameCount(count)
    pcm.withUnsafeBytes { bytes in
      for index in 0..<count {
        let offset = index * MemoryLayout<Int16>.size
        let sample = bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self)
        samples[index] = Float(Int16(littleEndian: sample)) / 32_768
      }
    }
    return buffer
  }
}
