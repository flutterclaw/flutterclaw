import Foundation
import Network
import dnssd

/// Looks for services on the local network, such as gateways on a computer at home.
///
/// Costs radio time, so it runs only between `start` and `stop`. The first use makes iOS ask the
/// user for the local network.
@MainActor
final class Discovery {
  private struct Search {
    let browser: NWBrowser
    var peers: [String: Peer] = [:]
  }

  private struct Peer {
    let txt: [String: String]
    let resolver: BonjourResolver?
    var isReported = false
  }

  var onFound: ((NativePeer) -> Void)?
  var onLost: ((_ name: String, _ type: String) -> Void)?

  /// The user does not let the app use the local network.
  var onDenied: ((_ type: String) -> Void)?

  private var searches: [String: Search] = [:]

  /// Peers that were found before are reported again when the search is already running, because
  /// whoever asks may be new.
  func start(_ type: String) {
    if let running = searches[type] {
      for peer in running.peers.values { peer.resolver?.repeatReply() }
      return
    }
    let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil), using: .init())
    browser.stateUpdateHandler = { [weak self] state in
      MainActor.assumeIsolated { self?.changed(state, type) }
    }
    browser.browseResultsChangedHandler = { [weak self] results, _ in
      MainActor.assumeIsolated { self?.changed(results, type) }
    }
    searches[type] = Search(browser: browser)
    browser.start(queue: .main)
  }

  func stop(_ type: String) {
    guard let search = searches.removeValue(forKey: type) else { return }
    search.browser.cancel()
    for peer in search.peers.values { peer.resolver?.cancel() }
  }

  private func changed(_ state: NWBrowser.State, _ type: String) {
    guard searches[type] != nil else { return }
    switch state {
    case .waiting(.dns(let code)), .failed(.dns(let code)):
      if code == kDNSServiceErr_PolicyDenied {
        onDenied?(type)
      } else if code == kDNSServiceErr_DefunctConnection {
        // The connection to the system does not survive that the app was suspended.
        restart(type)
      } else {
        Log.system.error("Cannot search the local network: \(code)")
      }
    case .failed(let error):
      Log.system.error("Cannot search the local network: \(error)")
    default: break
    }
  }

  private func restart(_ type: String) {
    let lost = searches[type].map { Array($0.peers.keys) } ?? []
    stop(type)
    for name in lost { onLost?(name, type) }
    start(type)
  }

  private func changed(_ results: Set<NWBrowser.Result>, _ type: String) {
    guard var search = searches[type] else { return }
    var seen: Set<String> = []
    for result in results {
      guard case .service(let name, _, let domain, _) = result.endpoint else { continue }
      seen.insert(name)
      var txt: [String: String] = [:]
      if case .bonjour(let record) = result.metadata { txt = record.dictionary }
      if let known = search.peers[name], known.txt == txt { continue }
      let before = search.peers[name]
      before?.resolver?.cancel()
      let resolver = BonjourResolver(name: name, type: type, domain: domain) {
        [weak self] host, port in
        self?.resolved(name, type, host: host, port: port)
      }
      search.peers[name] = Peer(
        txt: txt, resolver: resolver, isReported: before?.isReported ?? false)
    }
    let gone = search.peers.filter { !seen.contains($0.key) }
    for (name, peer) in gone {
      peer.resolver?.cancel()
      search.peers[name] = nil
    }
    searches[type] = search
    for (name, peer) in gone where peer.isReported { onLost?(name, type) }
  }

  private func resolved(_ name: String, _ type: String, host: String, port: Int) {
    guard let peer = searches[type]?.peers[name] else { return }
    searches[type]?.peers[name]?.isReported = true
    onFound?(
      NativePeer(name: name, type: type, host: host, port: Int64(port), txt: peer.txt))
  }
}
