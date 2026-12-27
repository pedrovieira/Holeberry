import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ServerScope")
struct ServerScopeTests {
  private let primary = ServerConfig(label: "A", url: "http://a.local", version: .v6)
  private let secondary = ServerConfig(label: "B", url: "http://b.local", version: .v6)

  @Test("Selecting all keeps the saved order")
  func selectAllKeepsSavedOrder() {
    #expect(ServerScope.all.select(from: [primary, secondary]).map(\.id) == [primary.id, secondary.id])
  }

  @Test("Selecting a known server returns that server")
  func selectKnownServer() {
    #expect(ServerScope.server(secondary.id).select(from: [primary, secondary]).map(\.id) == [secondary.id])
  }

  @Test("Selecting an unknown server returns nothing")
  func selectUnknownServer() {
    #expect(ServerScope.server(UUID()).select(from: [primary, secondary]).isEmpty)
  }

  @Test("Selecting no target returns nothing")
  func selectNoTarget() {
    #expect(ServerScope.noTarget.select(from: [primary, secondary]).isEmpty)
  }
}
