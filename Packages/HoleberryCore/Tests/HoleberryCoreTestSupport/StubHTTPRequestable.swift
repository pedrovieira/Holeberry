import Foundation
import HoleberryCore

/// Fixed session that returns one given data and response and records nothing.
public struct StubHTTPRequestable: HTTPRequestable {
  public let data: Data
  public let response: URLResponse

  public init(data: Data, response: URLResponse) {
    self.data = data
    self.response = response
  }

  public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    (data, response)
  }

  public func invalidateAndCancel() {}
}
