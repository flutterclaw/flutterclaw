import Foundation

/// The container of Apple for the same packets, a Core Audio Format file. Nothing is decoded.
enum OpusFile {
  static func data(_ sound: OggOpus) -> Data {
    let lengths = sound.packets.map(OggOpus.samples(in:))
    let held = lengths.reduce(0, +)
    // Zero says that every packet tells its own length.
    let usual = Set(lengths).count == 1 ? lengths[0] : 0

    var file = Data("caff".utf8)
    file.append(big: UInt16(1))
    file.append(big: UInt16(0))

    var description = Data()
    description.append(big: Double(OggOpus.rate).bitPattern)
    description.append(contentsOf: "opus".utf8)
    // The flags, and the bytes of a packet, which differ.
    description.append(big: UInt32(0))
    description.append(big: UInt32(0))
    description.append(big: UInt32(usual))
    description.append(big: UInt32(sound.channels))
    // The bits of a sample, which compressed sound does not have.
    description.append(big: UInt32(0))
    file.append(chunk: "desc", description)

    var table = Data()
    table.append(big: UInt64(sound.packets.count))
    table.append(big: UInt64(sound.length - sound.skipped))
    table.append(big: UInt32(sound.skipped))
    table.append(big: UInt32(held - sound.length))
    for (packet, length) in zip(sound.packets, lengths) {
      table.append(variable: packet.count)
      if usual == 0 { table.append(variable: length) }
    }
    file.append(chunk: "pakt", table)

    // It begins with how often it was edited.
    var content = Data(count: 4)
    for packet in sound.packets { content.append(packet) }
    file.append(chunk: "data", content)
    return file
  }
}

extension Data {
  fileprivate mutating func append(big number: some FixedWidthInteger) {
    Swift.withUnsafeBytes(of: number.bigEndian) { append(contentsOf: $0) }
  }

  fileprivate mutating func append(chunk name: String, _ content: Data) {
    append(contentsOf: name.utf8)
    append(big: UInt64(content.count))
    append(content)
  }

  /// Seven bits in each byte, the highest first. The top bit says that another byte follows.
  fileprivate mutating func append(variable number: Int) {
    var bytes = [UInt8(number & 0x7F)]
    var rest = number >> 7
    while rest > 0 {
      bytes.append(UInt8(rest & 0x7F) | 0x80)
      rest >>= 7
    }
    append(contentsOf: bytes.reversed())
  }
}
