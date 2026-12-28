import Speech

/// Writes down recordings with the recognition that works on the phone itself.
@MainActor
final class Hearing {
  /// Recordings are heard faster than they are spoken, but nobody waits for ever.
  private static var limit: UInt64 { 5 * 60 * 1_000_000_000 }

  /// The system refuses a second one, so they wait for each other.
  private var last: Task<String?, Never>?
  private var running: Recognition?

  /// Counts up when nobody wants an answer any more.
  private var round = 0

  /// Nil where the phone cannot do it.
  func transcribe(_ path: String, language: String?) async -> String? {
    // It is asked for when the user dictates, never in the middle of a chat with an agent.
    guard SFSpeechRecognizer.authorizationStatus() == .authorized,
      let recognizer = Self.recognizer(language), recognizer.supportsOnDeviceRecognition
    else { return nil }
    let (before, mine) = (last, round)
    let work = Task { @MainActor [weak self] in
      _ = await before?.value
      return await self?.hear(path, with: recognizer, in: mine)
    }
    last = work
    return await work.value
  }

  /// Which languages work without a connection only their recognizers know, and there are dozens.
  nonisolated static func languages() async -> HeardLanguages {
    let (all, offline) = await Task.detached {
      let all = SFSpeechRecognizer.supportedLocales()
      let offline = all.filter {
        SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition ?? false
      }
      return (all.map(tag), offline.map(tag))
    }.value
    return HeardLanguages(all: all, offline: offline)
  }

  /// `en-US` also where the system writes `en_US`.
  private nonisolated static func tag(_ locale: Locale) -> String {
    locale.identifier.replacingOccurrences(of: "_", with: "-")
  }

  /// Dart is gone, and with it everybody who asked.
  func stop() {
    round += 1
    running?.end()
  }

  private func hear(_ path: String, with recognizer: SFSpeechRecognizer, in mine: Int) async
    -> String?
  {
    let copy = await Task.detached { RecordingFile.copy(of: URL(fileURLWithPath: path)) }.value
    guard let copy else { return nil }
    defer { try? FileManager.default.removeItem(at: copy) }
    guard mine == round else { return nil }
    let recognition = Recognition(recognizer)
    running = recognition
    let limit = Task {
      try await Task.sleep(nanoseconds: Self.limit)
      recognition.end()
    }
    defer {
      limit.cancel()
      running = nil
    }
    return await recognition.run(copy)
  }

  /// The one for `language`, or for another country with the same language. Nil is that of the phone.
  private static func recognizer(_ language: String?) -> SFSpeechRecognizer? {
    let wanted = Locale(identifier: language ?? Locale.preferredLanguages.first ?? "en-US")
    if let recognizer = SFSpeechRecognizer(locale: wanted) { return recognizer }
    return SFSpeechRecognizer.supportedLocales()
      .filter { $0.languageCode == wanted.languageCode }
      .min { $0.identifier < $1.identifier }
      .flatMap(SFSpeechRecognizer.init(locale:))
  }
}

/// One recording.
@MainActor
private final class Recognition {
  private let recognizer: SFSpeechRecognizer
  private var task: SFSpeechRecognitionTask?
  private var answer: OneAnswer<String?>?

  init(_ recognizer: SFSpeechRecognizer) {
    self.recognizer = recognizer
  }

  func run(_ file: URL) async -> String? {
    let request = SFSpeechURLRecognitionRequest(url: file)
    request.requiresOnDeviceRecognition = true
    request.shouldReportPartialResults = false
    request.taskHint = .dictation
    if #available(iOS 16.0, *) { request.addsPunctuation = true }
    let text = try? await withCheckedThrowingContinuation { continuation in
      let answer = OneAnswer<String?>(continuation)
      self.answer = answer
      task = recognizer.recognitionTask(with: request) { result, error in
        if let result, result.isFinal {
          answer.succeed(result.bestTranscription.formattedString)
        } else if let error {
          Log.system.info("A recording was not written down: \((error as NSError).code)")
          answer.succeed(Self.isSilence(error) ? "" : nil)
        }
      }
    }
    return text ?? nil
  }

  func end() {
    task?.cancel()
    answer?.succeed(nil)
  }

  /// Nobody speaks in it. The number is not documented; the system says "No speech detected".
  private nonisolated static func isSilence(_ error: any Error) -> Bool {
    let error = error as NSError
    return error.domain == "kAFAssistantErrorDomain" && error.code == 1110
  }
}
