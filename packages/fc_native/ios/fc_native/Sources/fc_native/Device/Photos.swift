import Flutter
import Photos
import UIKit

/// The newest pictures of the user, scaled down to what a model needs.
@MainActor
enum PhotoLibrary {
  static var permission: DevicePermission {
    DevicePermission(PHPhotoLibrary.authorizationStatus(for: .readWrite))
  }

  static func requestPermission() async -> DevicePermission {
    DevicePermission(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
  }

  static func latest(limit: Int, maxSize: Int, quality: Int) async throws -> [PhotoData] {
    guard permission == .granted || permission == .limited else {
      throw NativeError(code: "permission", message: "Photos are not allowed", details: nil)
    }
    let pictures = await Task.detached(priority: .userInitiated) {
      let options = PHFetchOptions()
      options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
      options.fetchLimit = max(0, limit)
      let assets = PHAsset.fetchAssets(with: .image, options: options)
      var pictures: [Picture] = []
      for index in 0..<assets.count {
        // One after the other: each holds the full picture in memory for a moment.
        if let picture = await picture(
          of: assets.object(at: index), maxSize: maxSize, quality: quality)
        {
          pictures.append(picture)
        }
      }
      return pictures
    }.value
    return pictures.map {
      PhotoData(
        jpeg: FlutterStandardTypedData(bytes: $0.jpeg), width: Int64($0.width),
        height: Int64($0.height), takenMillis: $0.taken?.millis)
    }
  }

  private struct Picture: Sendable {
    let jpeg: Data
    let width: Int
    let height: Int
    let taken: Date?
  }

  /// Nil when the picture is only in iCloud and cannot be fetched now.
  nonisolated private static func picture(
    of asset: PHAsset, maxSize: Int, quality: Int
  ) async -> Picture? {
    let scale = min(
      1, Double(max(1, maxSize)) / Double(max(1, asset.pixelWidth, asset.pixelHeight)))
    let size = CGSize(
      width: (Double(asset.pixelWidth) * scale).rounded(),
      height: (Double(asset.pixelHeight) * scale).rounded())
    let options = PHImageRequestOptions()
    // The handler is called once in this mode, without a blurred picture first.
    options.deliveryMode = .highQualityFormat
    options.resizeMode = .exact
    options.isNetworkAccessAllowed = true
    let image: UIImage? = await withCheckedContinuation { continuation in
      PHImageManager.default().requestImage(
        for: asset, targetSize: size, contentMode: .aspectFit, options: options
      ) { image, info in
        if image == nil, let error = info?[PHImageErrorKey] {
          Log.device.error("No picture: \("\(error)")")
        }
        continuation.resume(returning: image)
      }
    }
    // Here and not above, where the system calls on the main thread.
    guard let image,
      let jpeg = image.jpegData(compressionQuality: Double(min(100, max(1, quality))) / 100)
    else { return nil }
    return Picture(
      jpeg: jpeg, width: Int(image.size.width * image.scale),
      height: Int(image.size.height * image.scale), taken: asset.creationDate)
  }
}

extension DevicePermission {
  init(_ status: PHAuthorizationStatus) {
    switch status {
    case .authorized: self = .granted
    // The user has chosen some pictures. The app sees those and no others.
    case .limited: self = .limited
    case .notDetermined: self = .notDetermined
    case .denied, .restricted: self = .denied
    @unknown default: self = .denied
    }
  }
}
