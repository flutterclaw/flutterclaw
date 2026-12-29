import Foundation

/// One line of a journey, see docs/device-tests.md.
struct JourneyStep: CustomStringConvertible {
  let line: Int
  let verb: String
  let argument: String

  var description: String { "line \(line): \(verb) \(argument)" }
}

struct JourneyChapter {
  let name: String
  var steps: [JourneyStep] = []

  /// The chapters of `text` for a device with these `traits`, such as `ios` and `phone`.
  static func read(_ text: String, traits: Set<String>) -> [JourneyChapter] {
    var chapters: [JourneyChapter] = []
    for (index, line) in text.components(separatedBy: "\n").enumerated() {
      var step = Substring(line.trimmingCharacters(in: .whitespaces))
      if step.isEmpty || step.hasPrefix("#") { continue }
      var fits = true
      while let trait = ["ios", "android", "phone", "tablet", "full", "play"].first(where: {
        step.hasPrefix($0 + ":")
      }) {
        fits = fits && traits.contains(trait)
        step = step.dropFirst(trait.count + 1).drop { $0 == " " }
      }
      guard fits else { continue }
      let parts = step.split(separator: " ", maxSplits: 1).map(String.init)
      let argument = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
      if parts[0] == "chapter" {
        chapters.append(JourneyChapter(name: argument))
      } else {
        let step = JourneyStep(line: index + 1, verb: parts[0], argument: argument)
        chapters[chapters.count - 1].steps.append(step)
      }
    }
    return chapters
  }
}
