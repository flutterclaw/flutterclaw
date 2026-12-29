import AVFoundation
import ImageIO
import MediaPlayer
import UIKit

/// What the app plays, as the system shows it: on the lock screen, in the control center, and to
/// headphones, a watch and a car.
///
/// The commands are taken only between `show` and `hide`. At all other times they belong to the
/// player of the user. The sound and the audio session are the business of lib/device.
@MainActor
final class Playing {
  /// What the user wants, apart from the system that said so.
  enum Press: Equatable, Sendable {
    case control(PlayingControl)
    case place(TimeInterval)
  }

  let events = EventHub<any PlayingEvent>()

  private let center = MPNowPlayingInfoCenter.default()
  private var now: PlayingNow?
  private var targets: [(command: MPRemoteCommand, target: Any)] = []
  private var artwork: MPMediaItemArtwork?
  private var reading: Task<Void, Never>?

  func show(_ now: PlayingNow) {
    let before = self.now
    self.now = now
    if now.picturePath != before?.picturePath { read(now.picturePath) }
    listen(now)
    center.nowPlayingInfo = Self.info(now, artwork: artwork)
  }

  func hide() {
    guard now != nil else { return }
    now = nil
    reading?.cancel()
    reading = nil
    artwork = nil
    for (command, target) in targets { command.removeTarget(target) }
    targets = []
    center.nowPlayingInfo = nil
  }

  func pressed(_ press: Press) {
    guard events.isListening else { return }
    switch press {
    case .control(let control):
      events.send(PlayingPressed(control: control))
    case .place(let seconds):
      guard seconds.isFinite, seconds >= 0 else { return }
      events.send(PlayingMoved(placeMillis: Int64(seconds * 1000)))
    }
  }

  /// The system counts on from here by itself, as fast as the rate says.
  static func info(_ now: PlayingNow, artwork: MPMediaItemArtwork?) -> [String: Any] {
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: now.title,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(now.placeMillis) / 1000,
      MPNowPlayingInfoPropertyPlaybackRate: now.speed,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
    ]
    if let artist = now.artist { info[MPMediaItemPropertyArtist] = artist }
    if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
    if let length = now.lengthMillis {
      info[MPMediaItemPropertyPlaybackDuration] = Double(length) / 1000
    } else {
      info[MPNowPlayingInfoPropertyIsLiveStream] = true
    }
    return info
  }

  // MARK: Commands

  private func listen(_ now: PlayingNow) {
    let commands = MPRemoteCommandCenter.shared()
    if targets.isEmpty {
      commands.skipBackwardCommand.preferredIntervals = [
        NSNumber(value: now.labels.backSeconds)
      ]
      commands.skipForwardCommand.preferredIntervals = [
        NSNumber(value: now.labels.forwardSeconds)
      ]
      let tell: @MainActor @Sendable (Press) -> Void = { [weak self] in self?.pressed($0) }
      let controls: [(MPRemoteCommand, PlayingControl)] = [
        (commands.playCommand, .play),
        (commands.pauseCommand, .pause),
        (commands.togglePlayPauseCommand, .toggle),
        (commands.stopCommand, .stop),
        (commands.skipBackwardCommand, .back),
        (commands.skipForwardCommand, .forward),
      ]
      for (command, control) in controls {
        let target = Self.target(of: command, tell: tell) { _ in Press.control(control) }
        targets.append((command: command, target: target))
      }
      let position = commands.changePlaybackPositionCommand
      let target = Self.target(of: position, tell: tell) { event in
        (event as? MPChangePlaybackPositionCommandEvent).map { Press.place($0.positionTime) }
      }
      targets.append((command: position, target: target))
    }
    // A radio station has no other place to go to.
    let canMove = now.lengthMillis != nil
    commands.skipBackwardCommand.isEnabled = canMove
    commands.skipForwardCommand.isEnabled = canMove
    commands.changePlaybackPositionCommand.isEnabled = canMove
  }

  /// Outside of the main actor, because the system does not promise the thread it calls on.
  private nonisolated static func target(
    of command: MPRemoteCommand,
    tell: @escaping @MainActor @Sendable (Press) -> Void,
    read: @escaping @Sendable (MPRemoteCommandEvent) -> Press?
  ) -> Any {
    command.addTarget { event in
      guard let press = read(event) else { return .commandFailed }
      onMain { tell(press) }
      return .success
    }
  }

  // MARK: The picture

  private func read(_ path: String?) {
    reading?.cancel()
    reading = nil
    artwork = nil
    guard let path else { return }
    reading = Task { [weak self] in
      let picture = await Self.picture(in: path)
      guard let picture, !Task.isCancelled, let self, let now = self.now else { return }
      self.artwork = Self.artwork(of: picture)
      self.center.nowPlayingInfo = Self.info(now, artwork: self.artwork)
    }
  }

  /// The one that most files with music or a podcast hold.
  private nonisolated static func picture(in path: String) async -> UIImage? {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let items = try? await asset.load(.commonMetadata),
      let item = AVMetadataItem.metadataItems(
        from: items, filteredByIdentifier: .commonIdentifierArtwork
      ).first,
      let data = try? await item.load(.dataValue)
    else { return nil }
    return smallPicture(data)
  }

  /// Somebody else may have made the file. Drawn at its own size, a picture of few bytes can take
  /// more memory than the app has.
  nonisolated static func smallPicture(_ data: Data) -> UIImage? {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 1024,
    ]
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    return UIImage(cgImage: image)
  }

  /// Outside of the main actor, because the system asks for the picture on a thread of its own.
  private nonisolated static func artwork(of picture: UIImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: picture.size) { _ in picture }
  }
}
