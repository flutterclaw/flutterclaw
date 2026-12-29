/// The contract of places for one engine. Everything that outlives the engine is in `FcNative`.
@MainActor
final class PlacesApi: @preconcurrency PlacesHostApi {
  private let places: Places

  init(_ places: Places) {
    self.places = places
  }

  func crossings() -> AsyncThrowingStream<NativeCrossing, any Error> { places.crossings.stream() }

  func access() -> NativePlaceAccess { places.access }

  func requestAccess() async -> NativePlaceAccess { await places.requestAccess() }

  func watch(places: [NativePlace]) { self.places.watch(places) }

  func confirm(receipt: String) { places.crossings.confirm(receipt) }
}
