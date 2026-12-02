import Foundation
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ServerScope")
struct ServerScopeTests {
  private let a = ServerConfig(label: "A", url: "http://a.local", version: .v6)
  private let b = ServerConfig(label: "B", url: "http://b.local", version: .v6)

  @Test("Selecting all keeps the saved order")
  func selectAllKeepsSavedOrder() {
    #expect(ServerScope.all.select(from: [a, b]).map(\.id) == [a.id, b.id])
  }

  @Test("Selecting a known server returns that server")
  func selectKnownServer() {
    #expect(ServerScope.server(b.id).select(from: [a, b]).map(\.id) == [b.id])
  }

  @Test("Selecting an unknown server returns nothing")
  func selectUnknownServer() {
    #expect(ServerScope.server(UUID()).select(from: [a, b]).isEmpty)
  }

  @Test("Selecting no target returns nothing")
  func selectNoTarget() {
    #expect(ServerScope.noTarget.select(from: [a, b]).isEmpty)
  }
}
