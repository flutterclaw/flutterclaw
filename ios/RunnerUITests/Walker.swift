import UIKit
import XCTest

/// Why a step could not be taken.
struct Lost: Error, CustomStringConvertible {
  let description: String
}

/// Uses the app the way a person does who hears its screen: by the names of what is on it.
@MainActor
final class Walker {
  /// Long, because the machines of a build server are slow and shared: a program on a Mac that is
  /// busy with a simulator has let the app wait for most of a minute.
  private nonisolated static let patience: TimeInterval = 60

  /// Nothing that can be touched is smaller than this, unless the edge of the page cuts it off: there
  /// the space around the button at the bottom covers it.
  private nonisolated static let leastSize: CGFloat = 24

  private let app = XCUIApplication()
  private let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  /// The directory for pictures.
  private let output: URL
  /// The program that plays everything around the phone. It runs on the computer.
  private let companion: URL?
  /// What the companion said last.
  private var answer = ""
  /// The last touch and the screen right before it, until something has come of it.
  private var touch: (place: CGPoint, before: UIImage)?
  /// Where the finger moved a list last. A wide window has two of them, and somebody who looks for
  /// something goes on in the same one, until they touch what they were looking for.
  private var column: CGFloat?
  /// What was strange about the last step, although it went well.
  private(set) var remark: String?

  init(output: URL, companion: URL?) {
    self.output = output
    self.companion = companion
  }

  func take(_ step: JourneyStep) throws {
    let argument = step.argument.replacingOccurrences(of: "$answer", with: answer)
    remark = nil
    // After these the same screen no longer means that nothing has come of the last touch.
    if ["open", "kill", "leave", "return", "back", "link", "turn"].contains(step.verb) {
      touch = nil
    }
    switch step.verb {
    case "open":
      // An app that ends in front of the user again and again looks like one that crashes.
      if app.state == .runningForeground { try leave() }
      // tour_main.dart reads it: Dart hides the variables of a process on iOS.
      try argument.write(toFile: "/tmp/flutterclaw-tour", atomically: true, encoding: .utf8)
      app.launch()
      column = nil
    case "tap": try tap(argument)
    case "hold": try point(reach(argument).middle).press(forDuration: 1)
    case "see": _ = try find(argument)
    case "await": _ = try find(argument, patience: 300)
    case "read": answer = try find(argument).said
    case "gone":
      try wait(for: "“\(argument)” is still there") {
        look(for: argument, toTouch: false) == nil
      }
    case "write": try write(argument)
    case "back": try goBack()
    case "drag":
      let words = argument.split(separator: " ", maxSplits: 1).map(String.init)
      // What it starts at can still be missing because the last touch was lost.
      let start = try words.count > 1 ? find(words[1]).middle : nil
      touch = nil
      drag(words.first == "up" ? -0.3 : 0.3, from: start)
      if let start { column = start.x }
    case "turn":
      XCUIDevice.shared.orientation = argument == "landscape" ? .landscapeLeft : .portrait
    case "leave": try leave()
    case "return": app.activate()
    case "kill": app.terminate()
    case "link":
      guard let link = URL(string: argument) else { throw Lost(description: "This is no link") }
      XCUIDevice.shared.system.open(link)
    case "allow": try answerSystem(argument)
    case "allow-if-asked":
      let button = system.alerts.buttons[argument].firstMatch
      if button.waitForExistence(timeout: 5) { button.tap() } else { remark = "iOS did not ask" }
    case "ask": answer = try ask(argument)
    case "shot": try shoot(argument)
    default: throw Lost(description: "Nobody knows how to do this")
    }
  }

  // MARK: - Looking

  private struct Thing {
    let frame: CGRect
    let canBeTouched: Bool
    let takesText: Bool
    let said: String
    /// Its place among all, and that of the last thing inside of it. Later ones are on top.
    let places: ClosedRange<Int>
    var isCovered = false

    var middle: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
  }

  private func find(
    _ name: String, toTouch: Bool = false, patience: TimeInterval = Walker.patience
  ) throws -> Thing {
    var thing: Thing?
    func isThere() -> Bool {
      thing = look(for: name, toTouch: toTouch)
      return thing != nil
    }
    let early = min(patience, 15)
    if (try? wait(for: "", patience: early, until: isThere)) == nil {
      if patience > early { _ = touchAgain() }
      try wait(for: "“\(name)” is not there", patience: patience - early, until: isThere)
    }
    return thing!
  }

  /// What is called `name`: exactly, or at the beginning, or somewhere. Of several the one on top.
  ///
  /// One picture of the whole tree is much faster than a query for each way to be called.
  private func look(for name: String, toTouch: Bool) -> Thing? {
    guard let root = try? app.snapshot() else { return nil }
    var found: [[Thing]] = [[], [], []]
    var touchable: [(place: Int, frame: CGRect)] = []
    var count = 0
    func visit(_ element: any XCUIElementSnapshot) {
      if element.elementType == .keyboard { return }
      count += 1
      let place = count
      let canBeTouched = ![.staticText, .other, .image, .navigationBar, .tabBar, .window,
        .scrollView, .application].contains(element.elementType)
      if canBeTouched { touchable.append((place, element.frame)) }
      element.children.forEach(visit)
      let said = Self.names(of: element)
      let fit: Int? =
        if said.contains(name) {
          0
        } else if said.contains(where: { $0.hasPrefix(name) }) {
          1
        } else if said.contains(where: { $0.contains(name) }) {
          2
        } else {
          nil
        }
      if let fit, !element.frame.isEmpty {
        found[fit].append(
          Thing(
            frame: element.frame, canBeTouched: canBeTouched,
            takesText: [.textField, .secureTextField, .textView].contains(element.elementType),
            said: said.joined(separator: " "), places: place...count))
      }
    }
    visit(root)
    guard let best = found.first(where: { !$0.isEmpty })?.sorted(by: {
      $0.places.lowerBound < $1.places.lowerBound
    }) else { return nil }
    var thing = (toTouch ? best.last(where: \.canBeTouched) : nil) ?? best.last!
    let isCut = min(thing.frame.width, thing.frame.height) < Self.leastSize
    thing.isCovered =
      isCut
      || touchable.contains {
        $0.place > thing.places.upperBound && $0.frame.contains(thing.middle)
      }
    return thing
  }

  private static func names(of element: any XCUIElementSnapshot) -> [String] {
    [
      element.identifier, element.label, element.title, element.value as? String ?? "",
      element.placeholderValue ?? "",
    ]
  }

  /// What is called `name`, which is moved into view first and has to stay where it is: a page that
  /// still moves puts something else under the finger. A long list does not know yet what is further
  /// down.
  private func reach(_ name: String) throws -> Thing {
    let window = app.windows.firstMatch.frame
    // Bars at both edges cover what is there.
    let free = window.insetBy(dx: 0, dy: window.height * 0.02)
    // A title like “Name and key” is no field “Name”, which may be further down.
    func appears(within patience: TimeInterval) -> Bool {
      let problem = "“\(name)” is not there"
      return
        (try? wait(for: problem, patience: patience) {
          look(for: name, toTouch: true)?.canBeTouched ?? false
        }) != nil
    }
    var isThere = appears(within: 8) || (touchAgain() && appears(within: 8))
    var tries = 0
    while !isThere, tries < 8 {
      drag(-0.3)
      isThere = appears(within: 1)
      tries += 1
    }
    var thing = try find(name, toTouch: true, patience: 1)
    tries = 0
    while thing.isCovered || !free.contains(thing.middle), tries < 8 {
      drag(thing.middle.y > window.midY ? -0.3 : 0.3)
      tries += 1
      thing = try find(name, toTouch: true)
    }
    // Something that never rests, such as an orb that breathes, is taken where it is.
    for _ in 0..<8 {
      RunLoop.current.run(until: Date().addingTimeInterval(0.2))
      let next = try find(name, toTouch: true)
      if next.middle == thing.middle { break }
      thing = next
    }
    return thing
  }

  private func point(_ place: CGPoint) -> XCUICoordinate {
    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: place.x, dy: place.y))
  }

  /// Where the keyboard writes.
  private var field: XCUIElement {
    app.descendants(matching: .any)
      .matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
  }

  private func wait(
    for problem: String, patience: TimeInterval = Walker.patience, until isDone: () -> Bool
  ) throws {
    let end = Date().addingTimeInterval(patience)
    var pause: TimeInterval = 0.2
    while !isDone() {
      if Date() > end { throw Lost(description: problem) }
      RunLoop.current.run(until: Date().addingTimeInterval(pause))
      // Every look goes through the whole screen on the main thread of the app. A long wait
      // leaves the app the time to do what is waited for.
      pause = min(pause * 1.2, 1)
    }
  }

  // MARK: - Doing

  /// The keyboard moves the page when it comes up, so the next step waits for it, and until this
  /// field has it: what is written next would go into the field that had it before.
  private func tap(_ name: String) throws {
    var thing = try reach(name)
    column = nil
    touch = (thing.middle, XCUIScreen.main.screenshot().image)
    point(thing.middle).tap()
    guard thing.takesText else { return }
    func hasKeyboard() -> Bool {
      guard let field = try? self.field.snapshot() else { return false }
      return Self.names(of: field).contains { $0.contains(name) }
        || field.frame.contains(thing.middle)
    }
    if (try? wait(for: "", patience: 8, until: hasKeyboard)) == nil {
      // Somebody whose finger has missed touches it once more. The journal says so, because it
      // could also be our fault.
      remark = "touched twice"
      thing = try reach(name)
      point(thing.middle).tap()
      try wait(for: "“\(name)” does not get the keyboard", patience: 15, until: hasKeyboard)
    }
    let keyboard = app.keyboards.firstMatch
    try? wait(for: "", patience: 3) { keyboard.exists }
  }

  /// A phone that is busy loses a short touch now and then, or takes it for a long one. Somebody who
  /// sees nothing come of it touches once more. The journal says so, because it could also be our
  /// fault.
  private func touchAgain() -> Bool {
    guard let last = touch else { return false }
    touch = nil
    guard Self.looksSame(last.before, XCUIScreen.main.screenshot().image) else { return false }
    remark = "the last touch had to be repeated"
    point(last.place).tap()
    return true
  }

  /// The keyboard of a simulator now and then loses all that is typed soon after it has come up, or
  /// takes long. Somebody who sees nothing appear touches the field once more and types again. The
  /// journal says so, because it could also be our fault. What only took long arrives after all, so
  /// an empty field is cleared of it first.
  private func write(_ text: String) throws {
    let field = self.field
    try wait(for: "Nothing takes text") { field.exists }
    let before = field.value as? String
    let isEmpty = before?.isEmpty ?? true || before == field.placeholderValue
    // A field can also go away with the last letter.
    func hasChanged() -> Bool { !field.exists || (field.value as? String) != before }
    for (count, patience) in [5.0, 15, 25].enumerated() {
      var clear = ""
      if count > 0 {
        remark = "typed \(count + 1) times"
        // In a text this would move the cursor.
        if isEmpty {
          point(CGPoint(x: field.frame.midX, y: field.frame.midY)).tap()
          // Keys arrive in their order, so this also deletes what is still on its way.
          clear = String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count * count)
        }
      }
      app.typeText(clear + text)
      if (try? wait(for: "", patience: patience, until: hasChanged)) != nil { return }
    }
    throw Lost(description: "Nothing takes text")
  }

  /// Goes to the home screen.
  private func leave() throws {
    XCUIDevice.shared.press(.home)
    try wait(for: "The app is still in front") { app.state != .runningForeground }
  }

  private func goBack() throws {
    for name in ["bar.fc.back", "Back", "Close", "Cancel"] {
      if let thing = look(for: name, toTouch: true) {
        return point(thing.middle).tap()
      }
    }
    throw Lost(description: "There is no way back")
  }

  /// Moves the finger by a part of the height of the window, away from `start` or where only the
  /// page answers.
  private func drag(_ part: CGFloat, from start: CGPoint? = nil) {
    let window = app.windows.firstMatch.frame
    let keyboard = app.keyboards.firstMatch
    var x = column ?? window.midX
    var end = window.height * 0.65
    if keyboard.exists {
      // Above the keyboard are its words and often a button, which does not move the page.
      end = keyboard.frame.minY - 180
      // A field would take the finger for its cursor, but not next to it.
      let field = self.field
      if field.exists { x = max(field.frame.minX - 5, 3) }
    }
    let start = start ?? CGPoint(x: x, y: part < 0 ? end : max(end - part * window.height, 130))
    // At the edges the finger belongs to the system.
    let edge = window.height / 12
    let target = min(max(start.y + part * window.height, edge), window.height - edge)
    point(start).press(forDuration: 0.05, thenDragTo: point(CGPoint(x: start.x, y: target)))
  }

  /// Presses a button of a question that iOS asks.
  private func answerSystem(_ label: String) throws {
    let button = system.alerts.buttons[label].firstMatch
    guard button.waitForExistence(timeout: Self.patience) else {
      throw Lost(description: "iOS does not ask")
    }
    button.tap()
  }

  private func ask(_ path: String) throws -> String {
    let path = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
    guard let url = companion.flatMap({ URL(string: path, relativeTo: $0) }) else {
      throw Lost(description: "There is no companion")
    }
    var result: Result<String, Lost>?
    let task = URLSession.shared.dataTask(with: url) { data, response, error in
      let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
      let isFine = (response as? HTTPURLResponse)?.statusCode == 200
      DispatchQueue.main.async {
        result =
          isFine
          ? .success(text)
          : .failure(Lost(description: "The companion: \(error?.localizedDescription ?? text)"))
      }
    }
    task.resume()
    try wait(for: "The companion does not answer") { result != nil }
    return try result!.get()
  }

  // MARK: - Pictures

  /// Takes a picture once the screen has come to rest, and writes down what a screen reader finds.
  func shoot(_ name: String) throws {
    var last = XCUIScreen.main.screenshot()
    let end = Date().addingTimeInterval(4)
    while Date() < end {
      RunLoop.current.run(until: Date().addingTimeInterval(0.2))
      let next = XCUIScreen.main.screenshot()
      let isStill = Self.looksSame(last.image, next.image)
      last = next
      if isStill { break }
    }
    try upright(last.image).write(to: output.appendingPathComponent("\(name).png"))
    try app.debugDescription.write(
      to: output.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
  }

  /// As the person sees it who holds the device. A device that is turned is photographed the other
  /// way, and at best a note in the picture says so, which few programs read.
  private func upright(_ picture: UIImage) -> Data {
    let window = app.windows.firstMatch.frame
    let hasNote = (window.width > window.height) == (picture.size.width > picture.size.height)
    let seen: UIImage =
      if !hasNote, let points = picture.cgImage {
        UIImage(cgImage: points, scale: picture.scale, orientation: .left)
      } else {
        picture
      }
    let format = UIGraphicsImageRendererFormat()
    format.scale = seen.scale
    format.preferredRange = .standard
    return UIGraphicsImageRenderer(size: seen.size, format: format).pngData { _ in
      seen.draw(at: .zero)
    }
  }

  /// An orb that breathes changes a few points, a page that moves changes most of them.
  private static func looksSame(_ a: UIImage, _ b: UIImage) -> Bool {
    let (a, b) = (points(of: a), points(of: b))
    let changed = zip(a, b).filter { abs(Int($0) - Int($1)) > 12 }.count
    return a.count == b.count && changed * 100 < a.count
  }

  private static func points(of image: UIImage) -> [UInt8] {
    let size = (width: 60, height: 120)
    var points = [UInt8](repeating: 0, count: size.width * size.height)
    points.withUnsafeMutableBytes { bytes in
      guard let picture = image.cgImage,
        let context = CGContext(
          data: bytes.baseAddress, width: size.width, height: size.height, bitsPerComponent: 8,
          bytesPerRow: size.width, space: CGColorSpaceCreateDeviceGray(),
          bitmapInfo: CGImageAlphaInfo.none.rawValue)
      else { return }
      context.draw(picture, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
    }
    return points
  }
}
