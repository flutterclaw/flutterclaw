import Foundation
import dnssd

/// Asks the system where a service runs, and again whenever that changes.
///
/// Network.framework only connects to a service; it does not tell the host and the port, which Dart
/// needs for a WebSocket. This C interface does.
@MainActor
final class BonjourResolver {
  private let onFound: (_ host: String, _ port: Int) -> Void
  private var service: DNSServiceRef?
  private var last: (host: String, port: Int)?

  /// Must be ended with `cancel`: the system holds on to the object until then.
  init?(
    name: String, type: String, domain: String, onFound: @escaping (String, Int) -> Void
  ) {
    self.onFound = onFound
    let context = Unmanaged.passRetained(self)
    let error = DNSServiceResolve(
      &service, 0, 0, name, type, domain,
      { _, _, _, error, _, host, port, _, _, context in
        guard let context else { return }
        let resolver = Unmanaged<BonjourResolver>.fromOpaque(context).takeUnretainedValue()
        let host = host.map { String(cString: $0) }
        MainActor.assumeIsolated {
          resolver.replied(error, host: host, port: Int(UInt16(bigEndian: port)))
        }
      }, context.toOpaque())
    guard error == kDNSServiceErr_NoError, let service else {
      Log.system.error("Cannot ask for a service: \(error)")
      context.release()
      return nil
    }
    DNSServiceSetDispatchQueue(service, .main)
  }

  func cancel() {
    guard let service else { return }
    self.service = nil
    // On the queue of the replies, so none can follow.
    DNSServiceRefDeallocate(service)
    Unmanaged.passUnretained(self).release()
  }

  func repeatReply() {
    if let last { onFound(last.host, last.port) }
  }

  private func replied(_ error: DNSServiceErrorType, host: String?, port: Int) {
    guard service != nil else { return }
    guard error == kDNSServiceErr_NoError, let host, port > 0 else {
      Log.system.error("A service did not say where it runs: \(error)")
      return
    }
    // Names come with the dot that ends an absolute name, which URLs do not have.
    let name = host.hasSuffix(".") ? String(host.dropLast()) : host
    guard last?.host != name || last?.port != port else { return }
    last = (name, port)
    onFound(name, port)
  }
}

/// Announces a port of this phone, on which Dart listens, to the local network.
@MainActor
final class BonjourAnnouncement {
  /// The connection to the system was lost, which happens while the app is suspended.
  private let onLost: () -> Void
  private var service: DNSServiceRef?

  /// Must be ended with `cancel`: the system holds on to the object until then.
  init?(
    type: String, name: String, port: Int, txt: [String: String], onLost: @escaping () -> Void
  ) {
    self.onLost = onLost
    guard let port = UInt16(exactly: port), port > 0 else { return nil }
    let record = TxtRecord.data(from: txt)
    let context = Unmanaged.passRetained(self)
    let error = record.withUnsafeBytes { bytes in
      DNSServiceRegister(
        &service, 0, 0, name, type, nil, nil, port.bigEndian, UInt16(bytes.count),
        bytes.baseAddress,
        { _, _, error, _, _, _, context in
          guard let context else { return }
          let announcement = Unmanaged<BonjourAnnouncement>.fromOpaque(context)
            .takeUnretainedValue()
          MainActor.assumeIsolated { announcement.replied(error) }
        }, context.toOpaque())
    }
    guard error == kDNSServiceErr_NoError, let service else {
      Log.system.error("Cannot announce a service: \(error)")
      context.release()
      return nil
    }
    DNSServiceSetDispatchQueue(service, .main)
  }

  func cancel() {
    guard let service else { return }
    self.service = nil
    DNSServiceRefDeallocate(service)
    Unmanaged.passUnretained(self).release()
  }

  private func replied(_ error: DNSServiceErrorType) {
    guard service != nil, error != kDNSServiceErr_NoError else { return }
    Log.system.error("The announcement ended: \(error)")
    if error == kDNSServiceErr_DefunctConnection { onLost() }
  }
}

/// The facts a service announces about itself, as RFC 6763 writes them.
enum TxtRecord {
  static func data(from facts: [String: String]) -> Data {
    var data = Data()
    for (key, value) in facts.sorted(by: { $0.key < $1.key }) {
      let entry = Data("\(key)=\(value)".utf8)
      guard let length = UInt8(exactly: entry.count), !key.isEmpty, data.count + entry.count < 1300
      else {
        Log.system.error("The fact \(key, privacy: .public) is too long to announce")
        continue
      }
      data.append(length)
      data.append(entry)
    }
    // An empty record is one empty string.
    return data.isEmpty ? Data([0]) : data
  }
}
