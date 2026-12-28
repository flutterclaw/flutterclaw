import Foundation
import UniformTypeIdentifiers

/// Tells files from texts and links among the things that another app hands over.
enum FileKind {
  /// Whether a file is what was copied, and not a text with pictures in it. The first thing that is
  /// one of the two decides, so that a picture can have a caption. `items` has the types of each.
  static func leads(_ items: [[UTType]]) -> Bool {
    for types in items {
      if best(of: types) != nil { return true }
      if types.contains(where: { $0.conforms(to: .plainText) }) { return false }
    }
    return false
  }

  /// What to take of one thing that is offered in `types`, the best form first. Nil when it is a text
  /// or a link, which are more useful as such than as a file.
  static func best(of types: [UTType]) -> UTType? {
    let data = types.filter { $0.conforms(to: .data) && !$0.conforms(to: .url) }
    // A text that comes from a file stays one.
    if types.contains(where: { $0.conforms(to: .fileURL) }) { return data.first }
    guard types.contains(where: { $0.conforms(to: .plainText) }) else { return data.first }
    // Text from a page or a note also comes with its fonts, as an archive that nobody asked for.
    // What is a picture before it is a text is a picture with a caption.
    return data.prefix { !$0.conforms(to: .text) }
      .first { $0.conforms(to: .image) || $0.conforms(to: .audiovisualContent) }
  }
}

/// What to call the copy of a file that another app hands over.
enum FileName {
  /// More bytes than this are no name for the file system. A Chinese character has three.
  private static let most = 255

  /// The name the other app gave, which often lacks the ending of the file at `url`.
  static func of(_ url: URL, suggested: String?) -> String {
    guard let suggested, !suggested.isEmpty else { return url.lastPathComponent }
    var name = suggested.replacingOccurrences(of: "/", with: "-")
    var ending = url.pathExtension.isEmpty ? "" : ".\(url.pathExtension)"
    if name.lowercased().hasSuffix(ending.lowercased()) {
      ending = String(name.suffix(ending.count))
      name.removeLast(ending.count)
    }
    while name.utf8.count + ending.utf8.count > most { name.removeLast() }
    return name + ending
  }
}
