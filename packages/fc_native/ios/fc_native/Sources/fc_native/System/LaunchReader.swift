import Foundation

/// Turns what opened the app into a purpose.
enum LaunchReader {
  enum Result: Equatable {
    case launch(NativeLaunch)

    /// The user tapped a run on the lock screen.
    case run(id: String, payload: String)
  }

  /// `key` proves that a link is one of ours. See `OpenLink`.
  static func read(url: URL, key: String?) -> Result {
    guard let link = OpenLink(url: url, key: key) else {
      return .launch(NativeLaunch(kind: .link, uri: url.absoluteString, files: []))
    }
    return read(link)
  }

  static func read(_ link: OpenLink) -> Result {
    let agent = link.agentId
    switch link.place {
    case .ask: return .launch(NativeLaunch(kind: .ask, files: [], agentId: agent))
    case .talk: return .launch(NativeLaunch(kind: .talk, files: [], agentId: agent))
    case .chat(let id):
      return .launch(NativeLaunch(kind: .chat, files: [], agentId: agent, targetId: id))
    case .inbox(let id):
      return .launch(NativeLaunch(kind: .inbox, files: [], agentId: agent, targetId: id))
    case .routine(let id):
      return .launch(NativeLaunch(kind: .routine, files: [], agentId: agent, targetId: id))
    case .run(let id, let payload): return .run(id: id, payload: payload)
    }
  }

  static func read(_ ticket: ShareTicket) -> NativeLaunch {
    NativeLaunch(
      kind: .share,
      uri: ticket.link,
      text: ticket.text,
      files: ticket.files.map {
        NativeFile(path: $0.path, name: $0.name, mimeType: $0.mimeType, size: Int64($0.size))
      },
      agentId: ticket.agentId
    )
  }
}
