import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("Server connection swap with in-flight calls")
struct ServerConnectionTests {
  @MainActor
  private final class Fixture {
    let oldClient: MockPiholeAPI
    let newClient: MockPiholeAPI
    let connection: ServerConnection

    init() {
      let oldClient = MockPiholeAPI()
      self.oldClient = oldClient
      self.newClient = MockPiholeAPI(id: oldClient.id)
      self.connection = ServerConnection(client: oldClient)
    }
  }

  @Test("A swap with no in-flight call closes the old client and the next call uses the new one")
  func swapWithoutInFlightClosesOldClient() async throws {
    let fixture = Fixture()
    fixture.connection.replaceConnection(with: fixture.newClient)
    await waitUntil { fixture.oldClient.closeCallCount == 1 }
    #expect(fixture.newClient.closeCallCount == 0)

    #expect(try await fixture.connection.checkStatus() == .enabled)
    #expect(fixture.newClient.checkStatusCallCount == 1)
    #expect(fixture.oldClient.checkStatusCallCount == 0)
    await settle()
    #expect(fixture.oldClient.closeCallCount == 1)
  }

  @Test("Swapping to the same client object does nothing")
  func sameClientIsIgnored() async throws {
    let fixture = Fixture()
    fixture.connection.replaceConnection(with: fixture.oldClient)
    await settle()
    #expect(fixture.oldClient.closeCallCount == 0)
    #expect(fixture.newClient.closeCallCount == 0)

    #expect(try await fixture.connection.checkStatus() == .enabled)
    #expect(fixture.oldClient.checkStatusCallCount == 1)
    #expect(fixture.newClient.checkStatusCallCount == 0)
  }

  @Test("An in-flight read finishes on the old client")
  func inFlightRead() async throws {
    let fixture = Fixture()
    let gate = CallGate()
    defer { gate.releaseAll() }
    fixture.oldClient.checkStatusHandler = {
      await gate.wait()
      return .disabled(remainingSeconds: 5)
    }

    let read = Task { try await fixture.connection.checkStatus() }
    await waitUntil { gate.waitingCount == 1 }
    fixture.connection.replaceConnection(with: fixture.newClient)
    #expect(fixture.oldClient.closeCallCount == 0)

    gate.releaseFirst()
    #expect(try await read.value == .disabled(remainingSeconds: 5))
    await waitUntil { fixture.oldClient.closeCallCount == 1 }

    #expect(try await fixture.connection.checkStatus() == .enabled)
    #expect(fixture.newClient.checkStatusCallCount == 1)
    #expect(fixture.oldClient.checkStatusCallCount == 1)
    await settle()
    #expect(fixture.oldClient.closeCallCount == 1)
  }

  @Test("Two swaps in a row retire each client exactly once")
  func twoSwapsInARow() async throws {
    let fixture = Fixture()
    let third = MockPiholeAPI(id: fixture.oldClient.id)
    let gate = CallGate()
    defer { gate.releaseAll() }
    fixture.oldClient.checkStatusHandler = {
      await gate.wait()
      return .enabled
    }

    let read = Task { try await fixture.connection.checkStatus() }
    await waitUntil { gate.waitingCount == 1 }
    fixture.connection.replaceConnection(with: fixture.newClient)
    await settle()
    #expect(fixture.oldClient.closeCallCount == 0)

    fixture.connection.replaceConnection(with: third)
    await waitUntil { fixture.newClient.closeCallCount == 1 }
    await settle()
    #expect(fixture.oldClient.closeCallCount == 0)
    #expect(third.closeCallCount == 0)

    gate.releaseFirst()
    _ = try await read.value
    await waitUntil { fixture.oldClient.closeCallCount == 1 }
    #expect(try await fixture.connection.checkStatus() == .enabled)
    #expect(third.checkStatusCallCount == 1)
    await settle()
    #expect(fixture.oldClient.closeCallCount == 1)
    #expect(fixture.newClient.closeCallCount == 1)
    #expect(third.closeCallCount == 0)
  }

  @Test("A non-retryable error after a swap reaches the caller and still closes the old client")
  func nonRetryableErrorAfterSwap() async throws {
    let fixture = Fixture()
    let gate = CallGate()
    defer { gate.releaseAll() }
    fixture.oldClient.checkStatusHandler = {
      await gate.wait()
      throw ServerError.unsupported("nope")
    }

    let read = Task { try await fixture.connection.checkStatus() }
    await waitUntil { gate.waitingCount == 1 }
    fixture.connection.replaceConnection(with: fixture.newClient)
    gate.releaseFirst()

    await #expect(throws: ServerError.unsupported("nope")) {
      _ = try await read.value
    }
    await waitUntil { fixture.oldClient.closeCallCount == 1 }
    await settle()
    #expect(fixture.oldClient.closeCallCount == 1)
  }

  @Test("A cancelled caller keeps the old client leased until its in-flight call returns")
  func cancelledCallerKeepsLeaseUntilCallReturns() async throws {
    let fixture = Fixture()
    let gate = CallGate()
    defer { gate.releaseAll() }
    fixture.oldClient.checkStatusHandler = {
      await gate.wait()
      return .enabled
    }

    let read = Task { try await fixture.connection.checkStatus() }
    await waitUntil { gate.waitingCount == 1 }
    fixture.connection.replaceConnection(with: fixture.newClient)
    read.cancel()
    await settle()
    #expect(fixture.oldClient.closeCallCount == 0)

    gate.releaseFirst()
    _ = try await read.value
    await waitUntil { fixture.oldClient.closeCallCount == 1 }
    await settle()
    #expect(fixture.oldClient.closeCallCount == 1)
  }

  @Test("close waits for a replaced client's pending close")
  func closeWaitsForPendingReplacedClientClose() async {
    let old = MockPiholeAPI()
    let new = MockPiholeAPI(id: old.id)
    let closeGate = CallGate()
    old.closeHandler = {
      await closeGate.wait()
    }
    let connection = ServerConnection(client: old)

    connection.replaceConnection(with: new)
    await waitUntil { old.closeCallCount == 1 }

    let closeReturned = CompletionFlag()
    let closeTask = Task { @MainActor in
      await connection.close()
      closeReturned.isSet = true
    }
    await settle()
    #expect(
      closeReturned.isSet == false,
      "close must wait for the close already started for the replaced client")

    closeGate.releaseAll()
    await waitUntil { closeReturned.isSet }
    #expect(closeReturned.isSet)
    #expect(new.closeCallCount == 1)
    _ = closeTask
  }

  @Test("a finished replaced-client close is forgotten")
  func finishedReplacedClientCloseIsForgotten() async {
    let old = MockPiholeAPI()
    let new = MockPiholeAPI(id: old.id)
    let connection = ServerConnection(client: old)

    connection.replaceConnection(with: new)
    await waitUntil { old.closeCallCount == 1 }
    await waitUntil { connection.pendingCloseCount == 0 }
    #expect(connection.pendingCloseCount == 0)
  }

  @Test("Decorator close also closes a retired client that is still in flight, once")
  func decoratorCloseClosesRetiredClientOnce() async throws {
    let fixture = Fixture()
    let gate = CallGate()
    defer { gate.releaseAll() }
    fixture.oldClient.checkStatusHandler = {
      await gate.wait()
      return .enabled
    }

    let read = Task { try await fixture.connection.checkStatus() }
    await waitUntil { gate.waitingCount == 1 }
    fixture.connection.replaceConnection(with: fixture.newClient)
    await fixture.connection.close()
    #expect(fixture.newClient.closeCallCount == 1)
    #expect(fixture.oldClient.closeCallCount == 1)

    gate.releaseFirst()
    _ = try await read.value
    await settle()
    #expect(fixture.oldClient.closeCallCount == 1)
    #expect(fixture.newClient.closeCallCount == 1)
  }
}
