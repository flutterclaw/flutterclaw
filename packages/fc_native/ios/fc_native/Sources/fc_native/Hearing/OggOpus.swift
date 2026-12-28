import Foundation

/// The packets of an Ogg file with Opus in it, as Telegram and Signal send voice notes. Apple can
/// decode Opus but not open Ogg.
struct OggOpus {
  /// How many samples a second Opus always counts.
  static var rate: Int { 48_000 }

  /// No packet holds more than 120 milliseconds (RFC 6716, section 3.4).
  private static var most: Int { 5_760 }

  /// Twelve hours, which is more than any voice note and fits into every field of a sound file.
  private static var longest: Int { 12 * 3_600 * rate }

  private(set) var channels = 0

  /// Samples at the beginning that are not meant to be heard.
  private(set) var skipped = 0

  /// The samples until the end of the sound, `skipped` included. Fewer than the packets hold when
  /// the last one is only partly used.
  private(set) var length = 0
  private(set) var packets: [Data] = []

  /// Nil for anything else, and for more than two channels.
  init?(_ file: Data) {
    var file = Reader(file)
    var serial: UInt32?
    var rest = Data()
    var found: [Data] = []
    while let page = Page(&file) {
      // A second stream, such as a picture, is not of interest.
      if serial == nil { serial = page.serial }
      guard page.serial == serial else { continue }
      // What belongs to a page that got lost is worthless.
      if !page.continues { rest = Data() }
      for piece in page.pieces {
        rest.append(piece.bytes)
        if piece.isEnd {
          found.append(rest)
          rest = Data()
        }
      }
      if page.position > 0 { length = Int(page.position) }
    }
    // The first packet tells about the sound, the second one holds the title and the like.
    guard found.count > 2 else { return nil }
    var head = Reader(found[0])
    guard head.bytes(8) == Data("OpusHead".utf8), head.number(1) != nil,
      let channels = head.number(1), (1...2).contains(channels), let skipped = head.number(2)
    else { return nil }
    self.channels = Int(channels)
    self.skipped = Int(skipped)
    packets = found.dropFirst(2).filter { !$0.isEmpty }
    // Anybody can send a file, also one that says that it is longer than numbers can count.
    var held = 0
    for packet in packets {
      let samples = Self.samples(in: packet)
      held += samples
      guard samples <= Self.most, held <= Self.longest else { return nil }
    }
    length = length > self.skipped ? min(length, held) : held
    guard length > self.skipped else { return nil }
  }

  /// How much sound a packet holds, from its first bytes (RFC 6716, section 3.1). At least 1, so that
  /// a broken one cannot stop the time.
  static func samples(in packet: Data) -> Int {
    guard let first = packet.first else { return 1 }
    let kind = Int(first >> 3)
    let frame: Int
    switch kind {
    case ..<12: frame = [480, 960, 1920, 2880][kind % 4]
    case ..<16: frame = [480, 960][kind % 2]
    default: frame = [120, 240, 480, 960][kind % 4]
    }
    switch first & 3 {
    case 0: return frame
    case 1, 2: return 2 * frame
    default: return max(1, Int(packet.dropFirst().first ?? 1) & 63) * frame
    }
  }
}

/// One page of an Ogg file (RFC 3533, section 6).
private struct Page {
  let serial: UInt32

  /// The first piece is the rest of a packet of the page before.
  let continues: Bool

  /// Samples until the end of this page, or -1 when no packet ends on it.
  let position: Int64
  private(set) var pieces: [(bytes: Data, isEnd: Bool)] = []

  init?(_ file: inout Reader) {
    guard file.bytes(4) == Data("OggS".utf8), file.number(1) == 0, let flags = file.number(1),
      let position = file.number(8), let serial = file.number(4),
      // The number of the page and its checksum.
      file.bytes(8) != nil,
      let count = file.number(1), let sizes = file.bytes(Int(count))
    else { return nil }
    self.continues = flags & 1 != 0
    self.position = Int64(bitPattern: position)
    self.serial = UInt32(serial)
    var size = 0
    for (index, part) in sizes.enumerated() {
      size += Int(part)
      let isEnd = part < 255
      guard isEnd || index == sizes.count - 1 else { continue }
      guard let bytes = file.bytes(size) else { return nil }
      pieces.append((bytes, isEnd))
      size = 0
    }
  }
}

/// Reads from the front and never past the end.
private struct Reader {
  private var rest: Data

  init(_ data: Data) { rest = data }

  mutating func bytes(_ count: Int) -> Data? {
    guard rest.count >= count else { return nil }
    defer { rest = rest.dropFirst(count) }
    return Data(rest.prefix(count))
  }

  /// A number of `size` bytes with the smallest byte first.
  mutating func number(_ size: Int) -> UInt64? {
    bytes(size)?.reversed().reduce(0) { $0 << 8 | UInt64($1) }
  }
}
