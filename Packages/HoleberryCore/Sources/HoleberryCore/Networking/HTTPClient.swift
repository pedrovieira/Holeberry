import Foundation

/// Sends one request and checks that the reply is HTTP.
/// It returns every status code: v6 needs the raw 401 to sign in again, and
/// the version detector reads a 400 as "this is v6".
struct HTTPClient: Sendable {
  let session: any HTTPRequestable

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let (data, response): (Data, URLResponse)
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      throw ServerError.transport(error)
    }
    guard let httpResponse = response as? HTTPURLResponse else {
      // No URL in the text: v5 puts the API token in the query.
      throw ServerError.unknown("Invalid response")
    }
    return (data, httpResponse)
  }
}
