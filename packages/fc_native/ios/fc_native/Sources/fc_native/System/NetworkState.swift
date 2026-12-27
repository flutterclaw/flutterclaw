import Foundation
import Network

/// What the default network of the phone allows.
struct NetworkState {
  let transport: NativeTransport
  let isOnline: Bool
  let isMetered: Bool
  let isConstrained: Bool
  let hasVpn: Bool
  let localAddresses: [String]

  /// Without a `path` nothing is known yet: the first one arrives a moment after the monitor
  /// started. Until then the phone counts as online, so that nothing gives up before it tried.
  init(path: NWPath?, addresses: [InterfaceAddress]) {
    localAddresses = addresses.filter(\.isReachable).map(\.address)
    let hasTunnelAddress = addresses.contains { $0.isTunnel && $0.isReachable }
    guard let path else {
      transport = .other
      isOnline = true
      isMetered = false
      isConstrained = false
      hasVpn = hasTunnelAddress
      return
    }
    isOnline = path.status == .satisfied
    isMetered = path.isExpensive
    isConstrained = path.isConstrained
    hasVpn =
      hasTunnelAddress
      || path.availableInterfaces.contains { InterfaceAddress.isTunnel($0.name) }
    transport = Self.transport(
      isOnline: isOnline, uses: path.usesInterfaceType, below: path.availableInterfaces.map(\.type))
  }

  /// With a VPN the path uses a tunnel, and the network below it is the next available one.
  static func transport(
    isOnline: Bool,
    uses: (NWInterface.InterfaceType) -> Bool,
    below: [NWInterface.InterfaceType]
  ) -> NativeTransport {
    guard isOnline else { return .none }
    for (type, transport) in known where uses(type) { return transport }
    for type in below {
      if let match = known.first(where: { $0.0 == type }) { return match.1 }
    }
    return .other
  }

  private static var known: [(NWInterface.InterfaceType, NativeTransport)] {
    [(.wifi, .wifi), (.wiredEthernet, .ethernet), (.cellular, .cellular)]
  }
}

/// One address of a network interface that is up.
struct InterfaceAddress: Equatable {
  let interface: String
  let address: String

  var isTunnel: Bool { Self.isTunnel(interface) }

  /// Whether another device could use the address: no mobile data, no loopback, no address that is
  /// only valid on one link, no radio of AirDrop.
  var isReachable: Bool {
    let isOurs = interface.hasPrefix("en") || interface.hasPrefix("bridge") || isTunnel
    let isLinkLocal = address.lowercased().hasPrefix("fe80:") || address.hasPrefix("169.254.")
    return isOurs && !isLinkLocal
  }

  static func isTunnel(_ interface: String) -> Bool {
    ["utun", "ipsec", "ppp", "tap", "tun"].contains { interface.hasPrefix($0) }
  }

  static func all() -> [InterfaceAddress] {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else {
      Log.system.error("Cannot read the network addresses: \(errno)")
      return []
    }
    defer { freeifaddrs(list) }
    var result: [InterfaceAddress] = []
    for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
      guard let entry = entry?.pointee, let address = entry.ifa_addr,
        Int32(entry.ifa_flags) & IFF_UP != 0,
        [AF_INET, AF_INET6].contains(Int32(address.pointee.sa_family))
      else { continue }
      var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      let status = getnameinfo(
        address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0,
        NI_NUMERICHOST)
      guard status == 0 else { continue }
      let bytes = host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:))
      result.append(
        InterfaceAddress(
          interface: String(cString: entry.ifa_name), address: String(decoding: bytes, as: UTF8.self)))
    }
    return result
  }
}
