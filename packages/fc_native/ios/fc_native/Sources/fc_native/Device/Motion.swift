import CoreMotion

/// How the user moved in the last days, which the motion chip of the phone records anyway.
@MainActor
final class Motion {
  private let activity = CMMotionActivityManager()
  private let pedometer = CMPedometer()
  private let queue = OperationQueue()

  var permission: DevicePermission {
    guard CMMotionActivityManager.isActivityAvailable() || CMPedometer.isStepCountingAvailable()
    else { return .unsupported }
    switch CMMotionActivityManager.authorizationStatus() {
    case .authorized: return .granted
    case .notDetermined: return .notDetermined
    case .denied, .restricted: return .denied
    @unknown default: return .denied
    }
  }

  /// iOS asks the user at the first question, there is no other way.
  func requestPermission() async -> DevicePermission {
    guard permission == .notDetermined else { return permission }
    let now = Date()
    do {
      // Some devices only count steps. The question is the same.
      if CMMotionActivityManager.isActivityAvailable() {
        _ = try await activities(from: now.addingTimeInterval(-60), to: now)
      } else {
        _ = try await count(from: now.addingTimeInterval(-60), to: now)
      }
    } catch {
      Log.device.info("The motion history is not available: \(error)")
    }
    return permission
  }

  func history(from start: Date, to end: Date, limit: Int) async throws -> [MotionPeriod] {
    try checkPermission()
    return MotionSample.periods(try await activities(from: start, to: end), until: end, limit: limit)
  }

  func steps(from start: Date, to end: Date) async throws -> StepCount {
    try checkPermission()
    guard CMPedometer.isStepCountingAvailable() else {
      throw NativeError(code: "unsupported", message: nil, details: nil)
    }
    return try await count(from: start, to: end)
  }

  private func count(from start: Date, to end: Date) async throws -> StepCount {
    try await withCheckedThrowingContinuation { continuation in
      pedometer.queryPedometerData(from: start, to: end) { data, error in
        guard let data else {
          continuation.resume(throwing: Self.failure(error))
          return
        }
        continuation.resume(
          returning: StepCount(
            steps: data.numberOfSteps.int64Value,
            distanceMeters: data.distance?.doubleValue,
            floorsUp: data.floorsAscended?.int64Value,
            floorsDown: data.floorsDescended?.int64Value
          ))
      }
    }
  }

  private func activities(from start: Date, to end: Date) async throws -> [MotionSample] {
    guard CMMotionActivityManager.isActivityAvailable() else {
      throw NativeError(code: "unsupported", message: nil, details: nil)
    }
    return try await withCheckedThrowingContinuation { continuation in
      activity.queryActivityStarting(from: start, to: end, to: queue) { found, error in
        guard let found else {
          continuation.resume(throwing: Self.failure(error))
          return
        }
        continuation.resume(returning: found.map(MotionSample.init))
      }
    }
  }

  private func checkPermission() throws {
    switch permission {
    case .unsupported: throw NativeError(code: "unsupported", message: nil, details: nil)
    case .denied:
      throw NativeError(code: "permission", message: "Motion is not allowed", details: nil)
    case .granted, .limited, .notDetermined: break
    }
  }

  nonisolated private static func failure(_ error: (any Error)?) -> NativeError {
    NativeError(code: "failed", message: error?.localizedDescription, details: nil)
  }
}

/// One change of the movement, as the phone noticed it.
struct MotionSample: Equatable, Sendable {
  let start: Date
  let kinds: [MotionKind]
  let confidence: Int

  /// The system reports when something began. Each period lasts until the next one begins, and
  /// neighbors that say the same are one. The newest come first when there are more than `limit`.
  static func periods(_ samples: [MotionSample], until end: Date, limit: Int) -> [MotionPeriod] {
    var periods: [MotionPeriod] = []
    for (index, sample) in samples.enumerated() {
      let next = index + 1 < samples.count ? samples[index + 1].start : end
      if let last = periods.last, last.kinds == sample.kinds {
        periods[periods.count - 1].endMillis = next.millis
        periods[periods.count - 1].confidence = max(last.confidence, Int64(sample.confidence))
      } else {
        periods.append(
          MotionPeriod(
            startMillis: sample.start.millis, endMillis: next.millis, kinds: sample.kinds,
            confidence: Int64(sample.confidence)))
      }
    }
    return Array(periods.reversed().prefix(max(0, limit)))
  }
}

extension MotionSample {
  init(_ activity: CMMotionActivity) {
    let known: [(Bool, MotionKind)] = [
      (activity.walking, .walking), (activity.running, .running), (activity.cycling, .cycling),
      (activity.automotive, .driving), (activity.stationary, .still),
    ]
    self.init(
      start: activity.startDate,
      kinds: known.filter(\.0).map(\.1),
      confidence: activity.confidence.rawValue
    )
  }
}
