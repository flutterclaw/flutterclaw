import ImageIO
import UIKit

/// The picture in a file, which anybody may have sent, as a model gets it.
enum PictureCopy {
  /// Nil when the system cannot read it. It is decoded at the size that is asked for: at its own,
  /// a picture of few bytes can take more memory than the app has.
  static func jpeg(path: String, maxSize: Int, quality: Int) -> Data? {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: min(8192, max(16, maxSize)),
    ]
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    format.preferredRange = .standard
    return UIGraphicsImageRenderer(bounds: bounds, format: format).jpegData(
      withCompressionQuality: Double(min(100, max(1, quality))) / 100
    ) { renderer in
      // JPEG has no transparency. Dark text on what is transparent would be on black.
      renderer.cgContext.setFillColor(UIColor.white.cgColor)
      renderer.cgContext.fill(bounds)
      UIImage(cgImage: image).draw(in: bounds)
    }
  }
}
