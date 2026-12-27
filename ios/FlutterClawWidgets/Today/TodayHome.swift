import SwiftUI
import WidgetKit

/// The square on the home screen. The whole of it is one target.
struct TodaySmall: View {
  let snapshot: WidgetSnapshot

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      TodayHeader(snapshot: snapshot)
      Spacer(minLength: 8)
      TodayTexts(snapshot: snapshot, lines: snapshot.nextRoutine == nil ? 3 : 1)
      if let next = snapshot.nextRoutine { TodayNext(next: next).padding(.top, 4) }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }
}

/// The wide one, with room for the two buttons.
struct TodayMedium: View {
  let snapshot: WidgetSnapshot

  var body: some View {
    HStack(spacing: 16) {
      TodaySmall(snapshot: snapshot)
      VStack(spacing: 8) {
        TodayButton(
          label: snapshot.askLabel, symbol: "bubble.left.fill", tint: snapshot.accent, place: .ask)
        TodayButton(
          label: snapshot.talkLabel, symbol: "waveform", tint: snapshot.accent, place: .talk)
      }
      .frame(maxWidth: 116)
    }
  }
}

/// The agent, and how many things wait.
private struct TodayHeader: View {
  @Environment(\.colorScheme) private var scheme

  let snapshot: WidgetSnapshot

  var body: some View {
    HStack {
      Orb(
        colors: snapshot.orb,
        ring: snapshot.waiting > 0 ? snapshot.attention.color(on: scheme) : nil
      )
      .frame(width: 36, height: 36)
      Spacer()
      if snapshot.waiting > 0 {
        Label {
          Text(snapshot.waiting, format: .number)
            .contentTransition(.numericText())
        } icon: {
          Image(systemName: "exclamationmark.bubble.fill")
        }
        .font(.headline)
        .tinted(snapshot.attention)
        .widgetAccentable()
        // The title says it in words.
        .accessibilityHidden(true)
      }
    }
  }
}

private struct TodayTexts: View {
  let snapshot: WidgetSnapshot
  let lines: Int

  var body: some View {
    Text(snapshot.title)
      .font(.headline)
      .lineLimit(2)
      .minimumScaleFactor(0.85)
    if !snapshot.line.isEmpty {
      Text(snapshot.line)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(lines)
        .privacySensitive()
    }
  }
}

private struct TodayNext: View {
  let next: WidgetSnapshot.NextRoutine

  var body: some View {
    Label {
      Text("\(TodayTime.text(next.at)) \(next.name)")
    } icon: {
      Image(systemName: "clock")
    }
    .font(.footnote)
    .foregroundStyle(.secondary)
    .lineLimit(1)
    .accessibilityLabel(Text("Next routine: \(next.name), \(TodayTime.text(next.at))"))
  }
}

private struct TodayButton: View {
  let label: String
  let symbol: String
  let tint: Tint
  let place: OpenLink.Place

  var body: some View {
    Link(destination: TodayLinks.url(place)) {
      Label {
        Text(label).foregroundStyle(.primary)
      } icon: {
        Image(systemName: symbol).tinted(tint)
      }
      .font(.subheadline.weight(.semibold))
      .lineLimit(1)
      .minimumScaleFactor(0.8)
      .padding(.horizontal, 12)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(.fill.tertiary, in: ContainerRelativeShape())
    }
    .widgetAccentable()
  }
}

/// Before the first start of the app.
struct TodayEmpty: View {
  let family: WidgetFamily

  var body: some View {
    switch family {
    case .accessoryInline: Text("Open FlutterClaw once")
    case .accessoryCircular:
      ZStack {
        AccessoryWidgetBackground()
        Image(systemName: "bubble.left.fill")
      }
      .accessibilityLabel(Text("Open FlutterClaw once"))
    default:
      Text("Open FlutterClaw once to fill this widget.")
        .font(family == .accessoryRectangular ? .footnote : .subheadline)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}
