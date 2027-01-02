import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest

@testable import fc_native

/// What a model gets in place of a large picture.
final class PictureCopyTests: XCTestCase {
  private var file: URL!

  override func setUp() {
    file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: file)
  }

  private func picture(_ width: CGFloat, _ height: CGFloat, isEmpty: Bool = false) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
      .image { if !isEmpty { $0.fill(CGRect(x: 0, y: 0, width: width, height: height)) } }
  }

  private func copy(maxSize: Int) throws -> UIImage {
    let jpeg = try XCTUnwrap(PictureCopy.jpeg(path: file.path, maxSize: maxSize, quality: 85))
    XCTAssertEqual(Array(jpeg.prefix(2)), [0xff, 0xd8])
    return try XCTUnwrap(UIImage(data: jpeg))
  }

  func testAPhotoIsMadeSmallerAndStandsUpright() throws {
    let image = try XCTUnwrap(picture(300, 200).cgImage)
    let target = try XCTUnwrap(
      CGImageDestinationCreateWithURL(
        file as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    // Lies on its side, as a phone held upright writes it.
    let turned = [kCGImagePropertyOrientation: 6] as CFDictionary
    CGImageDestinationAddImage(target, image, turned)
    XCTAssertTrue(CGImageDestinationFinalize(target))
    XCTAssertEqual(try copy(maxSize: 150).size, CGSize(width: 100, height: 150))
    XCTAssertEqual(try copy(maxSize: 2048).size, CGSize(width: 200, height: 300))
  }

  func testWhatIsTransparentTurnsWhite() throws {
    try XCTUnwrap(picture(20, 20, isEmpty: true).pngData()).write(to: file)
    let image = try XCTUnwrap(copy(maxSize: 2048).cgImage)
    var pixel: [UInt8] = [0, 0, 0, 0]
    let context = CGContext(
      data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    context?.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    XCTAssertGreaterThan(pixel[0], 250)
  }

  func testWhatIsNoPictureIsRefused() throws {
    try Data([1, 2, 3]).write(to: file)
    XCTAssertNil(PictureCopy.jpeg(path: file.path, maxSize: 2048, quality: 85))
    XCTAssertNil(PictureCopy.jpeg(path: file.path + "x", maxSize: 2048, quality: 85))
  }
}
