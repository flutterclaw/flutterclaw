import UIKit
import UniformTypeIdentifiers
import XCTest

@testable import fc_native

/// What goes over the clipboard, and what a share takes from it.
final class PastedFilesTests: XCTestCase {
  func testTextThatWasCopiedIsNoFile() {
    XCTAssertNil(FileKind.best(of: [.utf8PlainText]))
    XCTAssertNil(FileKind.best(of: [.url, .utf8PlainText]))
    // What Safari and Notes offer for a selected text.
    XCTAssertNil(FileKind.best(of: [.webArchive, .flatRTFD, .rtf, .html, .utf8PlainText]))
    // A text processor adds a picture of it.
    XCTAssertNil(FileKind.best(of: [.rtf, .html, .utf8PlainText, .png]))
  }

  func testPicturesAndDocumentsAreFiles() {
    XCTAssertEqual(FileKind.best(of: [.url, .png]), .png)
    XCTAssertEqual(FileKind.best(of: [.jpeg, .url, .utf8PlainText]), .jpeg)
    XCTAssertEqual(FileKind.best(of: [.pdf]), .pdf)
    XCTAssertEqual(FileKind.best(of: [.vCard]), .vCard)
    // A document of plain text, copied in the Files app.
    XCTAssertEqual(FileKind.best(of: [.plainText, .fileURL]), .plainText)
  }

  func testWhatComesFirstWasCopied() {
    XCTAssertFalse(FileKind.leads([]))
    XCTAssertFalse(FileKind.leads([[.url]]))
    XCTAssertFalse(FileKind.leads([[.html, .utf8PlainText]]))
    XCTAssertTrue(FileKind.leads([[.png]]))
    XCTAssertTrue(FileKind.leads([[.plainText, .fileURL]]))
    // A part of a page, then the pictures in it.
    XCTAssertFalse(FileKind.leads([[.html, .utf8PlainText], [.png]]))
    // A picture, then its caption.
    XCTAssertTrue(FileKind.leads([[.png], [.utf8PlainText]]))
    XCTAssertTrue(FileKind.leads([[.url], [.jpeg]]))
  }

  @MainActor
  func testAPictureOnTheClipboardIsSeen() {
    let board = UIPasteboard.withUniqueName()
    defer { UIPasteboard.remove(withName: board.name) }
    XCTAssertFalse(PastedFiles.exist(on: board))
    board.setData(Data([1]), forPasteboardType: UTType.png.identifier)
    XCTAssertTrue(PastedFiles.exist(on: board))
    board.string = "text"
    XCTAssertFalse(PastedFiles.exist(on: board))
  }

  func testCopiesKeepTheirName() {
    let copy = URL(fileURLWithPath: "/tmp/a.pdf")
    XCTAssertEqual(FileName.of(copy, suggested: "Trip/May"), "Trip-May.pdf")
    XCTAssertEqual(FileName.of(copy, suggested: "Trip.PDF"), "Trip.PDF")
    XCTAssertEqual(FileName.of(copy, suggested: nil), "a.pdf")
    XCTAssertEqual(FileName.of(URL(fileURLWithPath: "/tmp/a"), suggested: "Trip"), "Trip")
  }

  func testLongNamesFitInTheFileSystem() throws {
    let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
    for letter in ["a", "\u{62A5}", family] {
      let long = String(repeating: letter, count: 300)
      let name = FileName.of(URL(fileURLWithPath: "/tmp/a.pdf"), suggested: long)
      XCTAssertTrue(name.hasSuffix("\(letter).pdf"), "No character is cut in two")
      let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
      try Data().write(to: file)
      try FileManager.default.removeItem(at: file)
    }
  }

  @MainActor
  func testASecretStaysHereAndIsForgotten() {
    let now = Date(timeIntervalSince1970: 1_000)
    let options = CopiedText.options(true, now: now)
    XCTAssertEqual(options[.localOnly] as? Bool, true)
    XCTAssertEqual(options[.expirationDate] as? Date, Date(timeIntervalSince1970: 1_600))
    XCTAssertTrue(CopiedText.options(false, now: now).isEmpty)

    let board = UIPasteboard.withUniqueName()
    defer { UIPasteboard.remove(withName: board.name) }
    CopiedText.put("key", isSecret: true, on: board)
    XCTAssertEqual(board.string, "key")
    CopiedText.put("text", isSecret: false, on: board)
    XCTAssertEqual(board.string, "text")
  }
}
