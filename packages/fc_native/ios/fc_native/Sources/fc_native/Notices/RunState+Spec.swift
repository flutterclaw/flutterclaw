import Foundation

extension RunState {
  /// ActivityKit takes 4 KB for everything a Live Activity shows. The system cuts longer texts on
  /// the lock screen anyway.
  private static var titleBytes: Int { 360 }
  private static var stepBytes: Int { 720 }

  /// More do not fit next to each other on the lock screen.
  private static var buttonLimit: Int { 3 }

  init(_ run: RunSpec, now: Date = Date()) {
    let phase = Phase(run.phase)
    self.init(
      title: run.title.shortened(to: Self.titleBytes),
      step: run.step.shortened(to: Self.stepBytes),
      phase: phase,
      startedAt: Date(millis: run.startedAtMillis),
      endedAt: phase.isOver ? now : nil,
      stepsDone: run.stepsTotal == nil ? nil : run.stepsDone.map(Int.init),
      stepsTotal: run.stepsDone == nil ? nil : run.stepsTotal.map(Int.init),
      buttons: phase.isOver ? [] : run.buttons.prefix(Self.buttonLimit).map(Button.init),
      tint: Tint(light: UInt32(argb: run.tint.light), dark: UInt32(argb: run.tint.dark)),
      payload: run.payload
    )
  }

  /// Not a run of Dart: that the agents answer in the background.
  static var serviceId: String { "service" }

  /// The buttons of the service.
  static var stopId: String { "stop" }

  /// `look` is what the app gave the widgets last. It stands in for a face that Dart does not know
  /// yet.
  init(_ notice: NativeServiceNotice, since: Date, look: WidgetSnapshot?) {
    let orb = notice.orbColors.map(UInt32.init(argb:))
    let tint = notice.tint.map { Tint(light: UInt32(argb: $0.light), dark: UInt32(argb: $0.dark)) }
    func button(_ id: String, _ label: String?, opensApp: Bool) -> Button? {
      label.map {
        Button(id: id, label: $0, isDestructive: false, needsUnlock: false, opensApp: opensApp)
      }
    }
    self.init(
      title: notice.title.shortened(to: Self.titleBytes),
      step: notice.text.shortened(to: Self.stepBytes),
      phase: .answering,
      startedAt: since,
      endedAt: nil,
      stepsDone: nil,
      stepsTotal: nil,
      buttons: [
        button(Self.askId, notice.askLabel, opensApp: true),
        button(Self.talkId, notice.talkLabel, opensApp: true),
        button(Self.stopId, notice.stopLabel, opensApp: false),
      ].compactMap { $0 },
      tint: tint ?? look?.accent ?? Tint(light: 0xFF00_0000, dark: 0xFFFF_FFFF),
      payload: notice.agentId ?? "",
      orb: orb.count == 3 ? orb : look?.orb
    )
  }

  /// After this time without news the view says that it does not know any more how things stand. The
  /// app reports in time while it runs, see `Runs`. For what goes on day and night it does so less
  /// often.
  var freshness: TimeInterval { phase == .answering ? 30 * 60 : 5 * 60 }

  /// A question stays open until it is answered.
  var staleDate: Date? {
    phase == .working || phase == .answering ? Date(timeIntervalSinceNow: freshness) : nil
  }

  /// Decides which activity the Dynamic Island shows if there are several.
  var relevance: Double {
    switch phase {
    case .needsYou: return 100
    case .working: return 50
    case .answering: return 5
    case .done, .failed: return 10
    }
  }
}

extension RunState.Phase {
  init(_ phase: RunPhase) {
    switch phase {
    case .working: self = .working
    case .needsYou: self = .needsYou
    case .done: self = .done
    case .failed: self = .failed
    }
  }
}

extension RunState.Button {
  init(_ button: NoticeButton) {
    self.init(
      id: button.id,
      label: button.label,
      isDestructive: button.isDestructive,
      needsUnlock: button.needsUnlock,
      opensApp: button.opensApp || button.replyHint != nil
    )
  }
}

extension String {
  /// Cuts between characters. The limit is in bytes, because one character can have dozens.
  fileprivate func shortened(to bytes: Int) -> String {
    guard utf8.count > bytes else { return self }
    let ellipsis = "\u{2026}"
    var left = bytes - ellipsis.utf8.count
    let kept = prefix { character in
      left -= character.utf8.count
      return left >= 0
    }
    return kept.trimmingCharacters(in: .whitespaces) + ellipsis
  }
}
