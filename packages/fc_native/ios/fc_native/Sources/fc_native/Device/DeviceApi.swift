import AudioToolbox
import Flutter
import Foundation
import UIKit

/// What an agent can use on the phone and no plugin covers.
@MainActor
final class DeviceApi: @preconcurrency DeviceHostApi {
  private let alarmClock = AlarmClocks.make()
  private let composer = Composer()
  private lazy var allReminders = Reminders()
  private lazy var motion = Motion()

  // MARK: Clock

  func clock() -> ClockSupport {
    let isThere = alarmClock != nil
    return ClockSupport(
      alarms: isThere, timers: isThere, canList: isThere, canCancel: isThere,
      permission: alarmClock?.permission ?? .unsupported)
  }

  func requestClock() async throws -> DevicePermission {
    try await wrap { try await alarmClock?.requestPermission() ?? .unsupported }
  }

  func setAlarm(alarm: ClockAlarm) async throws -> String? {
    try await wrap { try await existingClock().set(alarm) }
  }

  func startTimer(seconds: Int64, label: String) async throws -> String? {
    try await wrap { try await existingClock().startTimer(seconds: seconds, label: label) }
  }

  func alarms() async throws -> [ClockAlarm] { try await wrap { try existingClock().alarms() } }

  func cancelAlarm(id: String) async throws { try await wrap { try existingClock().cancel(id) } }

  private func existingClock() throws -> any AlarmClock {
    guard let alarmClock else {
      throw NativeError(code: "unsupported", message: "Needs iOS 26.1", details: nil)
    }
    return alarmClock
  }

  // MARK: Reminders

  func remindersPermission() -> DevicePermission { allReminders.permission }

  func requestReminders() async throws -> DevicePermission {
    try await wrap { try await allReminders.requestPermission() }
  }

  func reminderLists() async throws -> [ReminderList] {
    try await wrap { try allReminders.lists() }
  }

  func reminders(query: ReminderQuery) async throws -> [Reminder] {
    try await wrap { try await allReminders.find(query) }
  }

  func reminder(id: String) async throws -> Reminder? {
    try await wrap { try allReminders.read(id) }
  }

  func saveReminder(reminder: Reminder) async throws -> Reminder {
    try await wrap { try allReminders.save(reminder) }
  }

  func deleteReminder(id: String) async throws { try await wrap { try allReminders.delete(id) } }

  // MARK: Photos

  func photosPermission() -> DevicePermission { PhotoLibrary.permission }

  func requestPhotos() async -> DevicePermission { await PhotoLibrary.requestPermission() }

  func latestPhotos(limit: Int64, maxSize: Int64, quality: Int64) async throws -> [PhotoData] {
    try await PhotoLibrary.latest(
      limit: Int(limit), maxSize: Int(maxSize), quality: Int(quality))
  }

  func copyPicture(
    path: String, maxSize: Int64, quality: Int64
  ) async -> FlutterStandardTypedData? {
    let jpeg = await Task.detached(priority: .userInitiated) {
      PictureCopy.jpeg(path: path, maxSize: Int(maxSize), quality: Int(quality))
    }.value
    return jpeg.map { FlutterStandardTypedData(bytes: $0) }
  }

  // MARK: Motion

  func motionPermission() -> DevicePermission { motion.permission }

  func requestMotion() async -> DevicePermission { await motion.requestPermission() }

  func motionHistory(
    fromMillis: Int64, toMillis: Int64, limit: Int64
  ) async throws -> [MotionPeriod] {
    try await motion.history(
      from: Date(millis: fromMillis), to: Date(millis: toMillis), limit: Int(limit))
  }

  func steps(fromMillis: Int64, toMillis: Int64) async throws -> StepCount {
    try await motion.steps(from: Date(millis: fromMillis), to: Date(millis: toMillis))
  }

  // MARK: Other apps

  func pressMediaKey(key: MediaKey) throws {
    throw NativeError(
      code: "unsupported", message: "iOS does not let an app control another one", details: nil)
  }

  /// iOS shows an app the volume only while it plays, and keeps changing it to the user.
  func volume(level: Double?) -> Double? { nil }

  /// The system plays nothing on an iPad, which has no motor, and does not say so.
  func vibrate() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else {
      throw NativeError(code: "unsupported", message: "This device cannot vibrate", details: nil)
    }
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
  }

  func composeMessage(recipients: [String], text: String) throws {
    try composer.message(to: recipients, text: text)
  }

  func dial(number: String) async throws { try await composer.dial(number) }

  func setTorch(on: Bool) async throws { try await wrap { try Torch.set(on) } }

  private func wrap<Value: Sendable>(
    _ work: @MainActor () async throws -> Value
  ) async throws -> Value {
    try await NativeError.wrap(work)
  }
}
