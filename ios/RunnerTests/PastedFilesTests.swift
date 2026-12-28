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

  func testCopiesKeepTheirName() {
    let copy = URL(fileURLWithPath: "/tmp/a.pdf")
    XCTAssertEqual(PastedFiles.name(copy, "Trip/May"), "Trip-May.pdf")
    XCTAssertEqual(PastedFiles.name(copy, nil), "a.pdf")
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
