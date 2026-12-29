import Foundation

/// `Fetching` over the network of the phone.
struct WebFetch: Fetching {
  private static let pieceSize = 1 << 16

  func fetch(_ request: URLRequest) async throws -> (
    response: HTTPURLResponse, body: AsyncThrowingStream<Data, any Error>
  ) {
    let (bytes, response) = try await URLSession.shared.bytes(for: request)
    guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    let body = AsyncThrowingStream<Data, any Error> { pieces in
      let reading = Task {
        do {
          var piece = Data(capacity: Self.pieceSize)
          for try await byte in bytes {
            piece.append(byte)
            guard piece.count == Self.pieceSize else { continue }
            pieces.yield(piece)
            piece.removeAll(keepingCapacity: true)
          }
          if !piece.isEmpty { pieces.yield(piece) }
          pieces.finish()
        } catch {
          pieces.finish(throwing: error)
        }
      }
      pieces.onTermination = { _ in reading.cancel() }
    }
    return (response, body)
  }
}
