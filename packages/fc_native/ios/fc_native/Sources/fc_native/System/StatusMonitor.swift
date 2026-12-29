import Network
import UIKit

/// The state of the phone: network, battery, heat, Low Power Mode, language.
///
/// Nothing is watched before `start`. The system then reports changes; nothing is polled.
@MainActor
final class StatusMonitor {
  var onChange: ((NativeStatus) -> Void)?

  private var observers: [any NSObjectProtocol] = []
  private var monitor: NWPathMonitor?
  private var path: NWPath?
  private var last: NativeStatus?
  private var isReportPending = false

  private static var watched: [Notification.Name] {
    [
      UIDevice.batteryLevelDidChangeNotification,
      UIDevice.batteryStateDidChangeNotification,
      ProcessInfo.thermalStateDidChangeNotification,
      .NSProcessInfoPowerStateDidChange,
      .NSSystemTimeZoneDidChange,
      NSLocale.currentLocaleDidChangeNotification,
      UIApplication.didEnterBackgroundNotification,
      // Not willEnterForeground, during which the state still says background.
      UIApplication.didBecomeActiveNotification,
    ]
  }

  func start() {
    guard monitor == nil else { return }
    UIDevice.current.isBatteryMonitoringEnabled = true
    // The system only reports the heat to those who have asked for it before.
    _ = ProcessInfo.processInfo.thermalState
    observers = Self.watched.map { name in
      // Some of these are posted on other threads.
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] _ in
        MainActor.assumeIsolated { self?.changed() }
      }
    }
    let monitor = NWPathMonitor()
    monitor.pathUpdateHandler = { [weak self] path in
      MainActor.assumeIsolated {
        guard let self, self.monitor != nil else { return }
        self.path = path
        self.changed()
      }
    }
    monitor.start(queue: .main)
    self.monitor = monitor
  }

  func stop() {
    monitor?.cancel()
    monitor = nil
    path = nil
    last = nil
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers = []
    UIDevice.current.isBatteryMonitoringEnabled = false
  }

  func current() -> NativeStatus {
    let device = UIDevice.current
    let wasMonitored = device.isBatteryMonitoringEnabled
    if !wasMonitored { device.isBatteryMonitoringEnabled = true }
    defer { if !wasMonitored { device.isBatteryMonitoringEnabled = false } }

    let network = NetworkState(path: path, addresses: InterfaceAddress.all())
    return NativeStatus(
      batteryPercent: device.batteryLevel < 0 ? nil : Int64((device.batteryLevel * 100).rounded()),
      isCharging: device.batteryState == .unknown ? nil : device.batteryState != .unplugged,
      isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
      thermal: NativeThermal(ProcessInfo.processInfo.thermalState),
      transport: network.transport,
      isOnline: network.isOnline,
      isProven: network.isOnline,
      isMetered: network.isMetered,
      isConstrained: network.isConstrained,
      hasVpn: network.hasVpn,
      localAddresses: network.localAddresses,
      timeZone: TimeZone.autoupdatingCurrent.identifier,
      locale: Locale.preferredLanguages.first ?? "en",
      isForeground: UIApplication.shared.applicationState != .background
    )
  }

  /// Several notifications often arrive together, such as those for the plug and the level.
  private func changed() {
    guard !isReportPending, monitor != nil else { return }
    isReportPending = true
    Task { [weak self] in
      guard let self else { return }
      self.isReportPending = false
      guard self.monitor != nil else { return }
      let status = self.current()
      guard status != self.last else { return }
      self.last = status
      self.onChange?(status)
    }
  }
}

extension NativeThermal {
  init(_ state: ProcessInfo.ThermalState) {
    switch state {
    case .nominal: self = .nominal
    case .fair: self = .fair
    case .serious: self = .serious
    case .critical: self = .critical
    @unknown default: self = .serious
    }
  }
}
