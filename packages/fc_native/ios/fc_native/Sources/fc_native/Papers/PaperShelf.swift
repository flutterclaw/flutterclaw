import PDFKit
import UIKit

/// The PDF files that Dart has open. An actor, so that reading never holds up the main thread and
/// only one page is in memory at a time.
actor PaperShelf {
  private static var largest: Int64 { 4096 }

  private var documents: [String: PDFDocument] = [:]

  func open(_ path: String, password: String?) throws -> (id: String, pages: Int) {
    guard FileManager.default.fileExists(atPath: path) else {
      throw NativeError(code: "notFound", message: "There is no file to read", details: nil)
    }
    guard let document = PDFDocument(url: URL(fileURLWithPath: path)) else {
      throw NativeError(code: "failed", message: "This is no PDF", details: nil)
    }
    if document.isLocked, !document.unlock(withPassword: password ?? "") {
      throw NativeError(code: "protected", message: "The file has a password", details: nil)
    }
    let id = UUID().uuidString
    documents[id] = document
    return (id, document.pageCount)
  }

  func text(_ id: String, page: Int64) throws -> String {
    try autoreleasepool { try find(id, page).string ?? "" }
  }

  func picture(_ id: String, page: Int64, maxSize: Int64) throws -> Data {
    try autoreleasepool {
      let size = CGFloat(min(max(maxSize, 1), Self.largest))
      return Self.draw(try find(id, page), size: size)
    }
  }

  func close(_ id: String) { documents[id] = nil }

  func closeAll() { documents = [:] }

  private func find(_ id: String, _ number: Int64) throws -> PDFPage {
    guard let document = documents[id], number >= 1, number <= document.pageCount,
      let page = document.page(at: Int(number) - 1)
    else {
      throw NativeError(code: "notFound", message: "There is no page \(number)", details: nil)
    }
    return page
  }

  private static func draw(_ page: PDFPage, size: CGFloat) -> Data {
    var paper = page.bounds(for: .cropBox).size
    // The box is that of the page before it is turned. Drawing turns it.
    if page.rotation % 180 != 0 { paper = CGSize(width: paper.height, height: paper.width) }
    let scale = size / max(paper.width, paper.height, 1)
    let bounds = CGRect(
      x: 0, y: 0, width: max(1, (paper.width * scale).rounded(.down)),
      height: max(1, (paper.height * scale).rounded(.down)))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
    return renderer.jpegData(withCompressionQuality: 0.85) { renderer in
      let context = renderer.cgContext
      context.setFillColor(UIColor.white.cgColor)
      context.fill(bounds)
      // A PDF counts from the bottom.
      context.translateBy(x: 0, y: bounds.height)
      context.scaleBy(x: scale, y: -scale)
      page.draw(with: .cropBox, to: context)
    }
  }
}
