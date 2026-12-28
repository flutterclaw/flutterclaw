import SwiftUI

struct ShareView: View {
  @ObservedObject var model: ShareModel

  var body: some View {
    NavigationStack {
      Group {
        switch model.phase {
        case .editing, .sending: ShareForm(model: model)
        case .saved:
          ShareMessage(
            symbol: "checkmark.circle",
            title: "Saved",
            text: "Open FlutterClaw to send it.")
        case .failed:
          ShareMessage(
            symbol: "exclamationmark.triangle",
            title: "Nothing was sent",
            text: "FlutterClaw cannot read what you shared. Try to open it in the app itself.")
        }
      }
      .navigationTitle(title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { toolbar }
    }
  }

  /// With more than one agent the name is in the row where the user chooses.
  private var title: Text {
    if model.agents.count == 1, let agent = model.agent { return Text("Send to \(agent.name)") }
    return Text("Send to an agent")
  }

  private var cancel: some ToolbarContent {
    ToolbarItem(placement: .cancellationAction) {
      Button("Cancel", role: .cancel) { model.close() }
    }
  }

  @ToolbarContentBuilder
  private var toolbar: some ToolbarContent {
    switch model.phase {
    case .editing:
      cancel
      ToolbarItem(placement: .confirmationAction) {
        Button("Send") { model.send() }.disabled(!model.canSend)
      }
    case .sending:
      cancel
      ToolbarItem(placement: .confirmationAction) { ProgressView() }
    case .saved, .failed:
      ToolbarItem(placement: .confirmationAction) {
        Button("Done") { model.close() }
      }
    }
  }
}

private struct ShareForm: View {
  @ObservedObject var model: ShareModel
  @FocusState private var isWriting: Bool

  var body: some View {
    Form {
      Section {
        TextField("Add a message", text: $model.comment, axis: .vertical)
          .lineLimit(3...8)
          .focused($isWriting)
        if let content = model.content {
          SharedThings(content: content)
        } else {
          ProgressView().frame(maxWidth: .infinity)
        }
      }
      if model.agents.count > 1 {
        Section {
          Picker("Agent", selection: $model.agentId) {
            ForEach(model.agents) { agent in
              AgentLabel(agent: agent).tag(Optional(agent.id))
            }
          }
          .pickerStyle(.navigationLink)
        }
      }
    }
    .disabled(model.phase == .sending)
    .onAppear { isWriting = true }
  }
}

private struct AgentLabel: View {
  let agent: Directory.Agent

  var body: some View {
    VStack(alignment: .leading) {
      Text(agent.name)
      if let subtitle = agent.subtitle {
        Text(subtitle).font(.footnote).foregroundStyle(.secondary)
      }
    }
  }
}

/// A short list of what will be sent.
private struct SharedThings: View {
  let content: ShareItems.Content

  /// More files than this are summed up in one row.
  private static let limit = 4

  var body: some View {
    ForEach(content.links, id: \.self) { link in
      row(link.host ?? link.absoluteString, "link")
    }
    ForEach(content.texts, id: \.self) { text in
      row(text, "text.quote")
    }
    ForEach(content.files.prefix(Self.limit), id: \.path) { file in
      row(file.name, symbol(for: file), size: file.size)
    }
    if content.files.count > Self.limit {
      row(String(localized: "More files: \(content.files.count - Self.limit)"), "doc.on.doc")
    }
    if content.failures > 0 {
      row(
        String(localized: "Not readable: \(content.failures)"), "exclamationmark.triangle")
    }
  }

  private func row(_ text: String, _ symbol: String, size: Int? = nil) -> some View {
    HStack {
      Label(text, systemImage: symbol).lineLimit(2)
      if let size {
        Spacer()
        Text(Int64(size), format: .byteCount(style: .file)).foregroundStyle(.secondary)
      }
    }
    .font(.subheadline)
  }

  private func symbol(for file: ShareTicket.File) -> String {
    switch file.mimeType.prefix(while: { $0 != "/" }) {
    case "image": return "photo"
    case "video": return "film"
    case "audio": return "waveform"
    default: return "doc"
    }
  }
}

private struct ShareMessage: View {
  let symbol: String
  let title: LocalizedStringKey
  let text: LocalizedStringKey

  var body: some View {
    VStack(spacing: 8) {
      Image(systemName: symbol)
        .font(.largeTitle)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
      Text(title).font(.title2.weight(.semibold))
      Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }
    .padding(32)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
