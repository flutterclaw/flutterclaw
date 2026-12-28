import UIKit
import UniformTypeIdentifiers

/// The pictures and files that the user has copied in another app.
@MainActor
enum PastedFiles {
  private static let most = 20

  /// Reads only the types, for which the system neither asks the user nor shows a notice.
  static func exist(on board: UIPasteboard = .general) -> Bool {
    let items = board.types(forItemSet: nil) ?? []
    return FileKind.leads(items.map { $0.compactMap { UTType($0) } })
  }

  /// Empty when the user has copied a text. The system asks the user before it hands them out,
  /// unless they come from this app.
  static func copy(into folder: URL) async throws -> [NativeFile] {
    guard UIApplication.shared.applicationState != .background else {
      throw NativeError(code: "background", message: "The app is not on the screen", details: nil)
    }
    guard exist() else { return [] }
    var files: [NativeFile] = []
    for provider in UIPasteboard.general.itemProviders.prefix(most) {
      guard
        let type = FileKind.best(of: provider.registeredTypeIdentifiers.compactMap { UTType($0) })
      else { continue }
      do {
        let place = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        files.append(try await copy(provider, as: type, into: place))
      } catch {
        // The user said no, or it is still in the cloud. The others are worth having.
        Log.system.error("Cannot read what was copied: \(error)")
      }
    }
    if files.isEmpty {
      throw NativeError(
        code: "notFound", message: "Nothing that was copied can be read", details: nil)
    }
    return files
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
    let name = FileName.of(url, suggested: suggested)
    let target = folder.appendingPathComponent(name, isDirectory: false)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: url, to: target)
    let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    return NativeFile(
      path: target.path, name: name,
      mimeType: type.preferredMIMEType ?? "application/octet-stream", size: Int64(size))
  }
}
