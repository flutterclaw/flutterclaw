import UniformTypeIdentifiers
import XCTest

@testable import fc_native

final class PastedFilesTests: XCTestCase {
  func testTextThatWasCopiedIsNoFile() throws {
    XCTAssertNil(PastedFiles.fileType(among: ["public.utf8-plain-text"]))
    XCTAssertNil(PastedFiles.fileType(among: ["public.url", "public.utf8-plain-text"]))
    XCTAssertEqual(PastedFiles.fileType(among: ["public.url", "public.png"]), .png)
    // A document of plain text, copied in the Files app.
    XCTAssertEqual(
      PastedFiles.fileType(among: ["public.plain-text", "public.file-url"]), .plainText)
    let copy = URL(fileURLWithPath: "/tmp/a.pdf")
    XCTAssertEqual(PastedFiles.name(copy, "Trip/May"), "Trip-May.pdf")
    XCTAssertEqual(PastedFiles.name(copy, nil), "a.pdf")
  }
}
