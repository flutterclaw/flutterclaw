import Foundation

/// A link with which our own widgets and Live Activities open a place in the app.
///
/// Every app and every web page can open the URL scheme of the app. A link of ours therefore
/// carries a key that only the app and its extensions can read. Without it a link is just a link:
/// Dart gets it as text and does nothing without asking the user.
public struct OpenLink: Equatable, Sendable {
  public enum Place: Equatable, Sendable {
    case ask
    case talk

    /// Nil for a new chat.
    case chat(String?)

    /// Nil for the inbox itself.
    case inbox(String?)
    case routine(String)

    /// The chat of a run. The payload is the one the run was shown with.
    case run(id: String, payload: String)
  }

  public static let scheme = "flutterclaw"

  /// The tab with the messengers and the switch to answer all the time. Everybody may open it, so it needs no key.
  public static var server: URL {
    var parts = URLComponents()
    parts.scheme = scheme
    parts.host = "server"
    guard let url = parts.url else { preconditionFailure("The parts above always make a URL") }
    return url
  }

  /// The host of every link of ours.
  private static let host = "open"

  public var place: Place

  /// Nil for the agent used last.
  public var agentId: String?

  public init(_ place: Place, agentId: String? = nil) {
    self.place = place
    self.agentId = agentId
  }

  /// Nil when `url` is not ours, or does not carry `key`.
  public init?(url: URL, key: String?) {
    guard let key, !key.isEmpty,
      let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
      parts.scheme?.lowercased() == Self.scheme, parts.host == Self.host
    else { return nil }
    let items = parts.queryItems ?? []
    func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
    guard value("key") == key else { return nil }

    switch parts.path {
    case "/ask": place = .ask
    case "/talk": place = .talk
    case "/chat": place = .chat(value("id"))
    case "/inbox": place = .inbox(value("id"))
    case "/routine":
      guard let id = value("id") else { return nil }
      place = .routine(id)
    case "/run":
      guard let id = value("id") else { return nil }
      place = .run(id: id, payload: value("payload") ?? "")
    default: return nil
    }
    agentId = value("agent")
  }

  /// Without a key the link opens the app and nothing else.
  public func url(key: String?) -> URL {
    var parts = URLComponents()
    parts.scheme = Self.scheme
    parts.host = Self.host
    var items: [URLQueryItem] = []
    switch place {
    case .ask: parts.path = "/ask"
    case .talk: parts.path = "/talk"
    case .chat(let id):
      parts.path = "/chat"
      items.append(URLQueryItem(name: "id", value: id))
    case .inbox(let id):
      parts.path = "/inbox"
      items.append(URLQueryItem(name: "id", value: id))
    case .routine(let id):
      parts.path = "/routine"
      items.append(URLQueryItem(name: "id", value: id))
    case .run(let id, let payload):
      parts.path = "/run"
      items.append(URLQueryItem(name: "id", value: id))
      items.append(URLQueryItem(name: "payload", value: payload))
    }
    items.append(URLQueryItem(name: "agent", value: agentId))
    items.append(URLQueryItem(name: "key", value: key))
    parts.queryItems = items.filter { $0.value != nil }
    guard let url = parts.url else { preconditionFailure("The parts above always make a URL") }
    return url
  }
}

/// The secret that tells our own links from those of others.
public enum LinkKey {
  private static let file = SharedFile<String>("link-key.json")

  /// Nil until the app ran once.
  public static var current: String? { file.read() }

  /// Called by the app when it starts; the extensions only read.
  public static func create(in file: SharedFile<String>? = nil) throws {
    let file = file ?? Self.file
    guard file.read() == nil else { return }
    try file.write(UUID().uuidString)
  }
}
