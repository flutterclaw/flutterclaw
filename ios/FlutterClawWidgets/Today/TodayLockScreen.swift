import SwiftUI
import WidgetKit

/// A circle on the lock screen: how many things wait, or the way to a new question.
struct TodayCircle: View {
  let snapshot: WidgetSnapshot

  var body: some View {
    ZStack {
      AccessoryWidgetBackground()
      if snapshot.waiting > 0 {
        VStack(spacing: 0) {
          Image(systemName: "exclamationmark.bubble.fill").font(.footnote)
          Text(snapshot.waiting, format: .number)
            .font(.title2.weight(.semibold))
            .minimumScaleFactor(0.6)
        }
        .widgetAccentable()
      } else {
        Image(systemName: "bubble.left.fill").font(.title2)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(snapshot.waiting > 0 ? snapshot.title : snapshot.askLabel))
  }
}

/// Three lines on the lock screen.
struct TodayLines: View {
  let snapshot: WidgetSnapshot

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Label {
        Text(snapshot.title)
      } icon: {
        Image(
          systemName: snapshot.waiting > 0 ? "exclamationmark.bubble.fill" : "bubble.left.fill")
      }
      .font(.headline)
      .lineLimit(1)
      .widgetAccentable()
      if !snapshot.line.isEmpty {
        Text(snapshot.line)
          .lineLimit(snapshot.nextRoutine == nil ? 2 : 1)
          .privacySensitive()
      }
      if let next = snapshot.nextRoutine {
        Text("\(TodayTime.text(next.at)) \(next.name)")
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .font(.subheadline)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

enum TodayTime {
  /// Only the time for today and tomorrow morning, and the day of the week with it later on.
  static func text(_ date: Date, now: Date = Date()) -> String {
    date.timeIntervalSince(now) < 12 * 3600
      ? date.formatted(date: .omitted, time: .shortened)
      : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
  }
}
