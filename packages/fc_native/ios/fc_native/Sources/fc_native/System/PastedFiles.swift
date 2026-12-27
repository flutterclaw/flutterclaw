import UIKit
import UniformTypeIdentifiers

/// The pictures and files that the user has copied in another app.
@MainActor
enum PastedFiles {
  private static let most = 20

  /// The system asks the user before it hands them out, unless they come from this app.
  static func copy(into folder: URL) async throws -> [NativeFile] {
    guard UIApplication.shared.applicationState != .background else {
      throw NativeError(code: "background", message: "The app is not on the screen", details: nil)
    }
    var files: [NativeFile] = []
    for provider in UIPasteboard.general.itemProviders.prefix(most) {
      guard let type = fileType(among: provider.registeredTypeIdentifiers) else { continue }
      do {
        let place = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        files.append(try await copy(provider, as: type, into: place))
      } catch {
        // The user said no, or it is still in the cloud. The others are worth having.
        Log.system.error("Cannot read what was copied: \(error)")
      }
    }
    return files
  }

  /// Nil for text and links, which are no files unless they were copied as one.
  nonisolated static func fileType(among identifiers: [String]) -> UTType? {
    let types = identifiers.compactMap { UTType($0) }
    let isFile = types.contains { $0.conforms(to: .fileURL) }
    return types.first {
      $0.conforms(to: .data) && !$0.conforms(to: .url) && (isFile || !$0.conforms(to: .text))
    }
  }

  private static func copy(
    _ provider: NSItemProvider, as type: UTType, into folder: URL
  ) async throws -> NativeFile {
    let suggested = provider.suggestedName
    return try await withCheckedThrowingContinuation { continuation in
      _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
        // The system removes the file as soon as this returns.
        continuation.resume(
          with: Result {
            guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
            return try take(url, suggested, type, into: folder)
          })
      }
    }
  }

  nonisolated private static func take(
    _ url: URL, _ suggested: String?, _ type: UTType, into folder: URL
  ) throws -> NativeFile {
    let name = Self.name(url, suggested)
    let target = folder.appendingPathComponent(name, isDirectory: false)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: url, to: target)
    let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    return NativeFile(
      path: target.path, name: name,
      mimeType: type.preferredMIMEType ?? "application/octet-stream", size: Int64(size))
  }

  /// The name the other app gave, which often lacks the extension.
  nonisolated static func name(_ url: URL, _ suggested: String?) -> String {
    guard let suggested, !suggested.isEmpty else { return url.lastPathComponent }
    let name = suggested.replacingOccurrences(of: "/", with: "-")
    let ending = url.pathExtension
    return ending.isEmpty || name.hasSuffix(".\(ending)") ? name : "\(name).\(ending)"
  }
}
