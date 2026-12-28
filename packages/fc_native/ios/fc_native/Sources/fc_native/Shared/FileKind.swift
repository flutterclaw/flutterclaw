import UniformTypeIdentifiers

/// Tells files from texts and links among the things that another app hands over.
enum FileKind {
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
