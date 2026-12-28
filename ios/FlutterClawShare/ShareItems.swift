import Foundation
import UniformTypeIdentifiers

/// What the other app handed over.
///
/// Nobody promises that the providers of the system work on more than one thread, so they stay on the
/// main one. They read on threads of their own, and nothing large is copied here.
@MainActor
struct ShareItems {
  /// Everything that belongs to one share.
  struct Content: Sendable {
    var texts: [String] = []
    var links: [URL] = []
    var files: [ShareTicket.File] = []

    /// How many things could not be read.
    var failures = 0

    var isEmpty: Bool { texts.isEmpty && links.isEmpty && files.isEmpty }
  }

  private let providers: [NSItemProvider]

  /// Some apps put the text of a post here instead of into an attachment.
  private let texts: [String]

  init(_ inputItems: [Any]) {
    let items = inputItems.compactMap { $0 as? NSExtensionItem }
    providers = items.flatMap { $0.attachments ?? [] }
    texts = items.compactMap { $0.attributedContentText?.string }
  }

  /// Copies files into `folder`, one after the other to keep the memory low.
  func load(into folder: URL) async -> Content {
    var content = Content()
    for (index, provider) in providers.enumerated() {
      do {
        try await load(provider, into: folder.appendingPathComponent("\(index)"), &content, index)
      } catch {
        Log.shared.error("Cannot read something that was shared: \(error)")
        content.failures += 1
      }
    }
    if content.texts.isEmpty { content.texts = texts.filter { !$0.isEmpty } }
    return content
  }

  private func load(
    _ provider: NSItemProvider, into folder: URL, _ content: inout Content, _ index: Int
  ) async throws {
    if let type = FileKind.best(of: provider.registeredContentTypes) {
      var file = try await provider.copyFile(as: type, into: folder)
      file.path = "\(index)/\(file.path)"
      content.files.append(file)
    } else if provider.canLoadObject(ofClass: URL.self) {
      let url = try await provider.value(of: URL.self)
      if url.isFileURL {
        // Some apps hand over a file only by its address.
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        let suggestedName = provider.suggestedName
        var file = try await Task.detached {
          try NSItemProvider.copy(url, suggestedName, type, into: folder)
        }.value
        file.path = "\(index)/\(file.path)"
        content.files.append(file)
      } else {
        content.links.append(url)
      }
    } else if provider.canLoadObject(ofClass: String.self) {
      content.texts.append(try await provider.value(of: String.self))
    } else {
      throw CocoaError(.fileReadUnsupportedScheme)
    }
  }
}

extension NSItemProvider {
  @MainActor
  fileprivate func value<Value>(of type: Value.Type) async throws -> Value
  where Value: _ObjectiveCBridgeable & Sendable, Value._ObjectiveCType: NSItemProviderReading {
    try await withCheckedThrowingContinuation { continuation in
      _ = loadObject(ofClass: type) { @Sendable value, error in
        if let value {
          continuation.resume(returning: value)
        } else {
          continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
        }
      }
    }
  }

  /// The path in the result is relative to `folder`.
  @MainActor
  fileprivate func copyFile(as type: UTType, into folder: URL) async throws -> ShareTicket.File {
    let suggestedName = suggestedName
    return try await withCheckedThrowingContinuation { continuation in
      _ = loadFileRepresentation(for: type) { @Sendable url, _, error in
        // The system removes the file as soon as this returns.
        continuation.resume(
          with: Result {
            guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
            return try Self.copy(url, suggestedName, type, into: folder)
          })
      }
    }
  }

  fileprivate static func copy(
    _ url: URL, _ suggestedName: String?, _ type: UTType, into folder: URL
  ) throws -> ShareTicket.File {
    let name = Self.name(url, suggestedName)
    let target = folder.appendingPathComponent(name, isDirectory: false)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: url, to: target)
    let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    return ShareTicket.File(
      name: name,
      mimeType: type.preferredMIMEType ?? "application/octet-stream",
      size: size,
      path: name)
  }

  /// The name the other app gave, which often lacks the extension.
  private static func name(_ url: URL, _ suggestedName: String?) -> String {
    guard let suggestedName, !suggestedName.isEmpty else { return url.lastPathComponent }
    let name = suggestedName.replacingOccurrences(of: "/", with: "-")
    let ending = url.pathExtension
    let isComplete = ending.isEmpty || name.lowercased().hasSuffix(".\(ending.lowercased())")
    return isComplete ? name : "\(name).\(ending)"
  }
}
