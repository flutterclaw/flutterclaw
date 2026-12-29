import CoreLocation
import UIKit

/// Tells when the phone enters or leaves a place.
///
/// iOS watches while the app is closed, over a restart of the phone as well, and starts the app for
/// a crossing. It reports nothing about where the phone is when it all begins. This object has to
/// exist soon after the process starts, or the crossing that started it is lost.
@MainActor
final class Places: NSObject {
  /// Tells the regions of this package from others.
  private static let prefix = "fc.place."
  private static let asked = "fc_native.places.asked"

  /// iOS shows its question at once or, if it was asked before, not at all.
  private static let questionNanos: UInt64 = 1_000_000_000

  /// The answer arrives together with the app on the screen, in no certain order.
  private static let answerNanos: UInt64 = 500_000_000

  let crossings: Crossings
  private let manager = CLLocationManager()

  /// Something happened that Dart should look at.
  var onCrossed: (() -> Void)?

  /// Nil until Dart said what it wants. What iOS watches from before stays until then.
  private var wanted: [NativePlace]?
  private var waiting: CheckedContinuation<Void, Never>?

  /// Counts the questions, so that what belongs to one does not end the next.
  private var question = 0

  init(journal: EventJournal<CrossingRecord>) {
    crossings = Crossings(journal: journal)
    super.init()
    manager.delegate = self
  }

  // MARK: Access

  var access: NativePlaceAccess {
    guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else {
      return .unsupported
    }
    return Self.access(
      manager.authorizationStatus,
      isExact: manager.accuracyAuthorization == .fullAccuracy,
      wasAsked: UserDefaults.standard.bool(forKey: Self.asked))
  }

  /// iOS asks once whether "while using the app" may become "always", and never again.
  static func access(
    _ status: CLAuthorizationStatus, isExact: Bool, wasAsked: Bool
  ) -> NativePlaceAccess {
    switch status {
    case .notDetermined: return .notDetermined
    case .authorizedAlways where isExact: return .granted
    case .authorizedWhenInUse where isExact && !wasAsked: return .notDetermined
    default: return .denied
    }
  }

  /// Two questions, because iOS puts the second only to somebody who agreed to the first.
  func requestAccess() async -> NativePlaceAccess {
    guard access == .notDetermined else { return access }
    if manager.authorizationStatus == .notDetermined {
      await ask { $0.requestWhenInUseAuthorization() }
    }
    if manager.authorizationStatus == .authorizedWhenInUse, access == .notDetermined {
      await ask { $0.requestAlwaysAuthorization() }
      UserDefaults.standard.set(true, forKey: Self.asked)
    }
    return access
  }

  private func ask(_ request: (CLLocationManager) -> Void) async {
    answered()
    question += 1
    await withCheckedContinuation { continuation in
      waiting = continuation
      request(manager)
      // Still active by then: iOS shows nothing.
      answerLater(after: Self.questionNanos, onlyIfActive: true)
    }
  }

  /// The question of the system is gone. Keeping things as they are is an answer that it does not
  /// report.
  func didBecomeActive() {
    guard waiting != nil else { return }
    answerLater(after: Self.answerNanos, onlyIfActive: false)
  }

  private func answerLater(after nanos: UInt64, onlyIfActive: Bool) {
    let asked = question
    Task { [weak self] in
      try? await Task.sleep(nanoseconds: nanos)
      guard let self, self.question == asked else { return }
      if onlyIfActive, UIApplication.shared.applicationState != .active { return }
      self.answered()
    }
  }

  private func answered() {
    waiting?.resume()
    waiting = nil
  }

  // MARK: Watching

  func watch(_ places: [NativePlace]) {
    wanted = places
    apply()
  }

  private func apply() {
    guard let wanted, access == .granted else { return }
    let regions = wanted.map(region)
    let current = manager.monitoredRegions.filter { $0.identifier.hasPrefix(Self.prefix) }
    let names = Set(regions.map(\.identifier))
    for region in current where !names.contains(region.identifier) {
      manager.stopMonitoring(for: region)
    }
    for region in regions {
      let known = current.first { $0.identifier == region.identifier } as? CLCircularRegion
      // Starting again would make iOS forget on which side the phone is.
      if let known, Self.isSame(known, region) { continue }
      manager.startMonitoring(for: region)
    }
  }

  private func region(_ place: NativePlace) -> CLCircularRegion {
    CLCircularRegion(
      center: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
      radius: min(place.radius, manager.maximumRegionMonitoringDistance),
      identifier: Self.prefix + place.id)
  }

  static func isSame(_ one: CLCircularRegion, _ other: CLCircularRegion) -> Bool {
    one.center.latitude == other.center.latitude
      && one.center.longitude == other.center.longitude
      && one.radius == other.radius
  }

  private func crossed(_ identifier: String, isInside: Bool) {
    guard identifier.hasPrefix(Self.prefix) else { return }
    crossings.send(
      CrossingRecord(
        placeId: String(identifier.dropFirst(Self.prefix.count)), isInside: isInside,
        atMillis: Int64(Date().timeIntervalSince1970 * 1000)))
    onCrossed?()
  }

  private func accessChanged() {
    if manager.authorizationStatus != .notDetermined { answered() }
    apply()
  }
}

extension Places: CLLocationManagerDelegate {
  nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
    let identifier = region.identifier
    onMain { [weak self] in self?.crossed(identifier, isInside: true) }
  }

  nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
    let identifier = region.identifier
    onMain { [weak self] in self?.crossed(identifier, isInside: false) }
  }

  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    onMain { [weak self] in self?.accessChanged() }
  }

  nonisolated func locationManager(
    _ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?,
    withError error: any Error
  ) {
    Log.system.error("A place is not watched: \(error)")
  }

  nonisolated func locationManager(
    _ manager: CLLocationManager, didFailWithError error: any Error
  ) {
    Log.system.error("No location: \(error)")
  }
}
