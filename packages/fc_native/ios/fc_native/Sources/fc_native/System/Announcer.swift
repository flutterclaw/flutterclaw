import Foundation

/// Keeps our own gateway announced on the local network for as long as Dart wants it.
@MainActor
final class Announcer {
  private struct Service {
    let type: String
    let name: String
    let port: Int
    let txt: [String: String]
  }

  private var wanted: Service?
  private var running: BonjourAnnouncement?

  func announce(type: String, name: String, port: Int, txt: [String: String]) throws {
    stop()
    wanted = Service(type: type, name: name, port: port, txt: txt)
    renew()
    if running == nil {
      wanted = nil
      throw NativeError(code: "failed", message: "Cannot announce the gateway", details: nil)
    }
  }

  func stop() {
    wanted = nil
    running?.cancel()
    running = nil
  }

  private func renew() {
    running?.cancel()
    running = wanted.flatMap { service in
      BonjourAnnouncement(
        type: service.type, name: service.name, port: service.port, txt: service.txt
      ) { [weak self] in self?.renew() }
    }
  }
}
