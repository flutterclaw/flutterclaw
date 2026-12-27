import Flutter

/// The contract for PDF files. See `PaperShelf`.
@MainActor
final class PapersApi: @preconcurrency PapersHostApi {
  private let shelf: PaperShelf

  init(_ shelf: PaperShelf) {
    self.shelf = shelf
  }

  func open(path: String, password: String?) async throws -> NativePaper {
    try await NativeError.wrap {
      let (id, pages) = try await shelf.open(path, password: password)
      return NativePaper(id: id, pages: Int64(pages))
    }
  }

  func text(id: String, page: Int64) async throws -> String {
    try await NativeError.wrap { try await shelf.text(id, page: page) }
  }

  func picture(id: String, page: Int64, maxSize: Int64) async throws -> FlutterStandardTypedData {
    let jpeg = try await NativeError.wrap {
      try await shelf.picture(id, page: page, maxSize: maxSize)
    }
    return FlutterStandardTypedData(bytes: jpeg)
  }

  func close(id: String) async { await shelf.close(id) }
}
