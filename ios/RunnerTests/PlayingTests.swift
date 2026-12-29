import MediaPlayer
import XCTest

@testable import fc_native

/// What the lock screen is told, and what it answers.
final class PlayingTests: XCTestCase {
  private static func now(
    length: Int64? = 600_000, speed: Double = 1, isPlaying: Bool = true
  ) -> PlayingNow {
    PlayingNow(
      title: "The news", artist: "The radio", picturePath: nil, lengthMillis: length,
      placeMillis: 5_000, speed: speed, isPlaying: isPlaying,
      labels: PlayingLabels(
        topic: "Sound", play: "Play", pause: "Pause", stop: "Stop", back: "Back",
        forward: "Forward", backSeconds: 15, forwardSeconds: 30))
  }

  @MainActor
  func testItIsShownUntilItIsHidden() {
    let playing = Playing()
    playing.show(Self.now())
    let info = MPNowPlayingInfoCenter.default().nowPlayingInfo
    XCTAssertEqual(info?[MPMediaItemPropertyTitle] as? String, "The news")
    XCTAssertEqual(info?[MPMediaItemPropertyArtist] as? String, "The radio")
    let commands = MPRemoteCommandCenter.shared()
    XCTAssertEqual(commands.skipForwardCommand.preferredIntervals, [30])
    XCTAssertTrue(commands.changePlaybackPositionCommand.isEnabled)
    playing.show(Self.now(length: nil))
    XCTAssertFalse(commands.changePlaybackPositionCommand.isEnabled)
    playing.hide()
    XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)
  }

  @MainActor
  func testPlaceAndLengthAreSeconds() {
    let info = Playing.info(Self.now(speed: 0, isPlaying: false), artwork: nil)
    XCTAssertEqual(info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 5)
    XCTAssertEqual(info[MPMediaItemPropertyPlaybackDuration] as? Double, 600)
    XCTAssertEqual(info[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 0)
    XCTAssertNil(info[MPNowPlayingInfoPropertyIsLiveStream])
    let radio = Playing.info(Self.now(length: nil), artwork: nil)
    XCTAssertNil(radio[MPMediaItemPropertyPlaybackDuration])
    XCTAssertEqual(radio[MPNowPlayingInfoPropertyIsLiveStream] as? Bool, true)
  }

  @MainActor
  func testALargePictureIsMadeSmaller() throws {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let large = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 1500), format: format)
      .pngData { $0.fill(CGRect(x: 0, y: 0, width: 3000, height: 1500)) }
    let small = try XCTUnwrap(Playing.smallPicture(large))
    XCTAssertEqual(small.size, CGSize(width: 1024, height: 512))
    XCTAssertNil(Playing.smallPicture(Data([1, 2, 3])))
  }

  @MainActor
  func testCommandsReachTheOneWhoPlays() async throws {
    let playing = Playing()
    // Of what was pressed while nobody listened nothing is told.
    playing.pressed(.control(.stop))
    var heard = playing.events.stream().makeAsyncIterator()
    playing.pressed(.control(.toggle))
    playing.pressed(.place(.nan))
    playing.pressed(.place(90.5))
    let first = try await heard.next() as? PlayingPressed
    XCTAssertEqual(first?.control, .toggle)
    let second = try await heard.next() as? PlayingMoved
    XCTAssertEqual(second?.placeMillis, 90_500)
  }
}
