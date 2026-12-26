import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("ServerLifecycleCoordinator")
struct ServerLifecycleCoordinatorTests {
  private let storage = MockConnectionStore()
  private let clientFactory = MockDNSClientFactory()
  private let versionDetector = MockPiholeVersionDetector()

  private func makeStack(start: Bool = true) -> ServerStack {
    makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      versionDetector: versionDetector,
      start: start
    )
  }

  private func makeLoadedStack() -> ServerStack {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    return makeStack()
  }

  @Test("starts empty")
  func startsEmpty() {
    let stack = makeStack()

    #expect(stack.registry.servers.isEmpty)
  }

  @Test("delete server removes it")
  func deleteServer() {
    let server = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [server]
    let stack = makeStack()

    stack.lifecycle.deleteServer(id: server.id)

    #expect(stack.registry.servers.isEmpty)
  }

  @Test("update server changes properties")
  func updateServer() {
    let server = ServerConfig(label: "Old", url: "http://old.com", version: .v6)
    storage.servers = [server]
    let stack = makeStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }

    stack.lifecycle.updateServer(id: id, label: "New", url: "http://new.com", credential: nil)

    #expect(stack.registry.servers[0].label == "New")
    #expect(stack.registry.servers[0].url == "http://new.com")
  }

  @Test("updateServer stores an empty label as nil")
  func updateServerStoresEmptyLabelAsNil() async throws {
    let stack = makeStack()
    try await stack.lifecycle.addServer(label: nil, url: "http://test.com", credential: "secret")
    let id = try #require(stack.registry.servers.first?.id)

    #expect(stack.lifecycle.updateServer(id: id, label: "", url: "http://test.com", credential: nil))
    #expect(stack.registry.servers.first?.label == nil)
    #expect(storage.servers.first?.label == nil)
  }

  @Test("updateServer clears a saved label when given a blank label", arguments: ["", "  "])
  func updateServerClearsLabelWhenBlank(label: String) throws {
    let server = ServerConfig(label: "Home", url: "http://test.com", version: .v6)
    storage.servers = [server]
    let stack = makeStack()

    #expect(stack.lifecycle.updateServer(id: server.id, label: label, url: "http://test.com", credential: nil))
    #expect(try #require(stack.registry.servers.first).label == nil)
    #expect(try #require(storage.servers.first).label == nil)
  }

  @Test("updateServer keeps the current label when the label is nil")
  func updateServerKeepsLabelWhenNil() {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }

    #expect(stack.lifecycle.updateServer(id: id, label: nil, url: "http://test.com", credential: nil))
    #expect(stack.registry.servers.first?.label == "Test")
    #expect(storage.servers.first?.label == "Test")
  }

  @Test("update server with credential saves to keychain")
  func updateServerWithCredential() {
    let server = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [server]
    let stack = makeStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }

    stack.lifecycle.updateServer(id: id, label: "Updated", url: "http://test.com", credential: "new-password")

    #expect(storage.credentials[id] == "new-password")
  }

  @Test("updateServer rejects an invalid URL before any state or persistence change")
  func updateServerRejectsInvalidURL() {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let savesBefore = storage.saveServersCallCount
    let credentialSavesBefore = storage.saveCredentialCallCount
    let credentialDeletesBefore = storage.deleteCredentialCallCount
    let revisionBefore = stack.registry.servers.first?.connectionRevision

    let updated = stack.lifecycle.updateServer(
      id: id, label: "Changed", url: "ftp://host", credential: "new-password")

    #expect(updated == false)
    #expect(stack.registry.servers.first?.url == "http://test.com")
    #expect(stack.registry.servers.first?.connectionRevision == revisionBefore)
    #expect(storage.credentials[id] == "old-password")
    #expect(storage.saveServersCallCount == savesBefore)
    #expect(storage.saveCredentialCallCount == credentialSavesBefore)
    #expect(storage.deleteCredentialCallCount == credentialDeletesBefore)
  }

  @Test("updateServer refuses a version change")
  func updateServerRefusesVersionChange() {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v5)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let stack = makeStack()
    let buildsBefore = clientFactory.buildClientCallCount
    let savesBefore = storage.saveServersCallCount
    let credentialSavesBefore = storage.saveCredentialCallCount
    let credentialDeletesBefore = storage.deleteCredentialCallCount

    let updated = stack.lifecycle.updateServer(
      id: config.id, label: "Renamed", url: "http://test.com", credential: "new-password", kind: .pihole(.v6))

    #expect(updated == false)
    #expect(stack.registry.servers.first?.version == .v5)
    #expect(stack.registry.servers.first?.label == "Test")
    #expect(
      clientFactory.buildClientCallCount == buildsBefore,
      "a refused version change must not build a new client")
    #expect(storage.credentials[config.id] == "old-password")
    #expect(storage.saveCredentialCallCount == credentialSavesBefore)
    #expect(storage.deleteCredentialCallCount == credentialDeletesBefore)
    #expect(storage.saveServersCallCount == savesBefore)
  }

  @Test("updateServer normalizes a pasted admin URL and reconnects to the base")
  func updateServerNormalizesAdminURLAndReconnects() {
    let config = ServerConfig(label: "Old", url: "http://old.hole", version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let stack = makeStack()
    let buildsBefore = clientFactory.buildClientCallCount

    let updated = stack.lifecycle.updateServer(
      id: config.id, label: "Old", url: "http://new.hole/admin/settings/dhcp", credential: nil)

    #expect(updated)
    #expect(stack.registry.servers.first?.url == "http://new.hole")
    #expect(storage.servers.first?.url == "http://new.hole")
    #expect(
      clientFactory.buildClientCallCount == buildsBefore + 1,
      "a new base URL builds a replacement client")
    #expect(
      clientFactory.buildClientLastConfig?.url == "http://new.hole",
      "the replacement client uses the normalized base URL")
  }

  @Test("updateServer treats a pasted admin URL of the same base as unchanged")
  func updateServerSameBaseAdminURLDoesNotReconnect() {
    let config = ServerConfig(label: "Home", url: "http://pi.hole", version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let stack = makeStack()
    let buildsBefore = clientFactory.buildClientCallCount

    let updated = stack.lifecycle.updateServer(
      id: config.id, label: "Home", url: "http://pi.hole/admin/settings/dhcp", credential: nil)

    #expect(updated)
    #expect(stack.registry.servers.first?.url == "http://pi.hole")
    #expect(storage.servers.first?.url == "http://pi.hole")
    #expect(
      clientFactory.buildClientCallCount == buildsBefore,
      "the pasted admin path must not count as a URL change")
  }

  @Test("updateServer keeps an unchanged stored URL verbatim")
  func updateServerKeepsLegacyURLOnLabelOnlyEdit() {
    let legacyURL = "https://proxy/admin/pihole"
    let config = ServerConfig(label: "Proxy", url: legacyURL, version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let stack = makeStack()
    let buildsBefore = clientFactory.buildClientCallCount

    let updated = stack.lifecycle.updateServer(id: config.id, label: "Renamed", url: legacyURL, credential: nil)

    #expect(updated)
    #expect(stack.registry.servers.first?.url == legacyURL)
    #expect(storage.servers.first?.url == legacyURL)
    #expect(
      clientFactory.buildClientCallCount == buildsBefore,
      "an unchanged URL must not reconnect")
  }

  @Test("updateServer keeps an unchanged stored URL verbatim on re-authentication")
  func updateServerKeepsLegacyURLOnReauthentication() {
    let legacyURL = "https://proxy/admin/pihole"
    let config = ServerConfig(label: "Proxy", url: legacyURL, version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let stack = makeStack()

    let updated = stack.lifecycle.updateServer(
      id: config.id, label: "Proxy", url: legacyURL, credential: "new-password")

    #expect(updated)
    #expect(stack.registry.servers.first?.url == legacyURL)
    #expect(storage.servers.first?.url == legacyURL)
    #expect(clientFactory.buildClientCallCount == 2, "a new credential reconnects")
    #expect(
      clientFactory.buildClientLastConfig?.url == legacyURL,
      "the rebuilt client keeps the unchanged stored URL")
  }

  @Test("updateServer ignores surrounding whitespace on an unchanged stored URL")
  func updateServerIgnoresSurroundingWhitespace() {
    let legacyURL = "https://proxy/admin/pihole"
    let config = ServerConfig(label: "Proxy", url: legacyURL, version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let stack = makeStack()
    let buildsBefore = clientFactory.buildClientCallCount

    let updated = stack.lifecycle.updateServer(
      id: config.id, label: "Renamed", url: "  https://proxy/admin/pihole\n", credential: nil)

    #expect(updated)
    #expect(stack.registry.servers.first?.url == legacyURL)
    #expect(storage.servers.first?.url == legacyURL)
    #expect(
      clientFactory.buildClientCallCount == buildsBefore,
      "surrounding whitespace must not reconnect")
  }

  @Test("updateServer keeps an unchanged stored URL verbatim without a loaded service")
  func updateServerKeepsLegacyURLWithoutService() {
    let legacyURL = "https://proxy/admin/pihole"
    let config = ServerConfig(label: "Proxy", url: legacyURL, version: .v5)
    storage.servers = [config]
    clientFactory.buildClientError = ServerError.unknown("service not built at start")
    let stack = makeStack()
    #expect(stack.registry.handle(for: config.id) == nil, "start could not build a handle")
    clientFactory.buildClientError = nil

    let updated = stack.lifecycle.updateServer(id: config.id, label: "Renamed", url: legacyURL, credential: nil)

    #expect(updated)
    #expect(stack.registry.servers.first?.url == legacyURL)
    #expect(storage.servers.first?.url == legacyURL)
  }

  @Test("delete server removes credential from keychain")
  func deleteServerRemovesCredential() {
    let server = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [server]
    storage.credentials[server.id] = "secret"
    let stack = makeStack()
    #expect(storage.credentials[server.id] != nil)

    stack.lifecycle.deleteServer(id: server.id)

    #expect(stack.registry.servers.isEmpty)
    #expect(storage.credentials[server.id] == nil)
  }

  @Test("max 2 servers enforced")
  func maxServersEnforced() async {
    let server1 = ServerConfig(label: "A", url: "http://a.com", version: .v6)
    let server2 = ServerConfig(label: "B", url: "http://b.com", version: .v6)
    storage.servers = [server1, server2]
    let stack = makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      versionDetector: versionDetector,
      start: false
    )
    stack.lifecycle.start()
    let buildsBefore = clientFactory.buildClientCallCount
    let detectsBefore = versionDetector.detectCallCount

    let error = await #expect(throws: HoleberryError.self) {
      try await stack.lifecycle.addServer(label: "C", url: "http://c.com", credential: "secret")
    }

    #expect(error == .maxServersReached(max: 2))
    #expect(stack.registry.servers.map(\.id) == [server1.id, server2.id])
    #expect(
      clientFactory.buildClientCallCount == buildsBefore,
      "the limit is enforced before any version detection or service build")
    #expect(versionDetector.detectCallCount == detectsBefore, "the limit is enforced before version detection")
    #expect(storage.servers.map(\.id) == [server1.id, server2.id], "the rejected add persists nothing")
  }

  @Test("addServer rejects non-HTTP URLs before version detection")
  func addServerRejectsInvalidURLBeforeDetection() async {
    let stack = makeStack()
    let detectCallsBefore = versionDetector.detectCallCount

    let error = await #expect(throws: ServerError.self) {
      try await stack.lifecycle.addServer(label: "Bad", url: "ftp://host", credential: "secret")
    }

    #expect(error == .invalidServerURL)
    #expect(versionDetector.detectCallCount == detectCallsBefore)
    #expect(stack.registry.servers.isEmpty)
    #expect(storage.servers.isEmpty)
  }

  @Test("addServer registers server and stores credential in keychain")
  func addServerSuccess() async throws {
    let stack = makeStack()

    try await stack.lifecycle.addServer(label: "Test", url: "http://test.com", credential: "secret")

    #expect(stack.registry.servers.count == 1)
    #expect(stack.registry.servers[0].label == "Test")
    #expect(stack.registry.servers[0].version == .v6)
    #expect(storage.credentials[stack.registry.servers[0].id] == "secret")
    #expect(clientFactory.buildClientCallCount == 1)
  }

  @Test("addServer stores a blank label as nil", arguments: ["", "  "])
  func addServerStoresBlankLabelAsNil(label: String) async throws {
    let stack = makeStack()

    try await stack.lifecycle.addServer(label: label, url: "http://test.com", credential: "secret")

    let registered = try #require(stack.registry.servers.first)
    let stored = try #require(storage.servers.first)
    #expect(registered.label == nil)
    #expect(stored.label == nil)
  }

  @Test("addServer normalizes a pasted admin URL before detection and storage")
  func addServerNormalizesAdminURL() async throws {
    let stack = makeStack()

    try await stack.lifecycle.addServer(
      label: "Home", url: "http://pi.hole/admin/settings/dhcp", credential: "secret")

    #expect(stack.registry.servers.count == 1)
    #expect(stack.registry.servers[0].url == "http://pi.hole")
    #expect(storage.servers.first?.url == "http://pi.hole")
    #expect(
      versionDetector.detectLastBaseURL?.absoluteString == "http://pi.hole",
      "version detection must use the normalized base URL")
  }

  @Test("addServer accepts an empty credential for password-less instances")
  func addServerWithEmptyCredential() async throws {
    let stack = makeStack()

    try await stack.lifecycle.addServer(label: "Open", url: "http://test.com", credential: "")

    #expect(stack.registry.servers.count == 1)
    #expect(stack.registry.servers[0].version == .v6)
    #expect(
      storage.credentials[stack.registry.servers[0].id] == nil,
      "password-less servers store no credential in the keychain"
    )
  }

  @Test("addServer stores no credential when the server reports password-less")
  func addServerStoresNoCredentialWhenServerReportsPasswordless() async throws {
    let stack = makeStack()
    let service = MockPiholeAPI(url: "http://test.com", version: .v6)
    service.isPasswordless = true
    clientFactory.buildClientStub = service
    defer { clientFactory.buildClientStub = nil }

    try await stack.lifecycle.addServer(label: "Open", url: "http://test.com", credential: "junk")

    #expect(stack.registry.servers.count == 1)
    #expect(
      storage.credentials[stack.registry.servers[0].id] == nil,
      "junk credential must not be stored for password-less servers"
    )
  }

  @Test("addServer throws and leaves nothing registered when credential save fails")
  func addServerKeychainFailureLeavesNoPartialState() async {
    let stack = makeStack()
    storage.saveCredentialStub = .failure(ServerError.unknown("keychain unavailable"))

    await #expect(throws: ServerError.self) {
      try await stack.lifecycle.addServer(label: "Test", url: "http://test.com", credential: "secret")
    }
    #expect(stack.registry.servers.isEmpty)
    #expect(storage.servers.isEmpty)
    #expect(storage.credentials.isEmpty)
  }

  @Test("addServer checks the credential with one verify call")
  func addServerChecksCredentialWithVerifyCall() async throws {
    let stack = makeStack()
    let service = MockPiholeAPI(url: "http://test.com", version: .v6)
    clientFactory.buildClientStub = service
    defer { clientFactory.buildClientStub = nil }

    try await stack.lifecycle.addServer(label: "Home", url: "http://test.com", credential: "pw")

    #expect(service.verifyCredentialCallCount == 1)
    #expect(service.checkStatusCallCount == 0)
    #expect(storage.credentials[stack.registry.servers[0].id] == "pw")
  }

  @Test("a cancelled add saves nothing after the credential check")
  func cancelledAddSavesNothing() async {
    let stack = makeStack()
    let gate = CallGate()
    let service = MockPiholeAPI(url: "http://test.com", version: .v6)
    // The probe ignores cancellation, so only the coordinator's own check can
    // stop a cancelled add from persisting.
    service.verifyCredentialHandler = { await gate.wait() }
    clientFactory.buildClientStub = service
    defer { clientFactory.buildClientStub = nil }

    let addTask = Task {
      try await stack.lifecycle.addServer(label: "Home", url: "http://test.com", credential: "pw")
    }
    await waitUntil { gate.waitingCount == 1 }
    addTask.cancel()
    gate.releaseAll()

    await #expect(throws: CancellationError.self) {
      try await addTask.value
    }
    #expect(stack.registry.servers.isEmpty)
    #expect(storage.servers.isEmpty)
    #expect(storage.credentials.isEmpty)
    #expect(service.closeCallCount == 1)
  }

  @Test("addServer saves nothing when the credential check fails")
  func addServerCredentialFailureSavesNothing() async {
    let stack = makeStack()
    let service = MockPiholeAPI(url: "http://test.com", version: .v6)
    service.verifyCredentialStub = .failure(ServerError.invalidCredentials)
    clientFactory.buildClientStub = service
    defer { clientFactory.buildClientStub = nil }

    await #expect(throws: ServerError.invalidCredentials) {
      try await stack.lifecycle.addServer(label: "Home", url: "http://test.com", credential: "pw")
    }

    #expect(stack.registry.servers.isEmpty)
    #expect(storage.credentials.isEmpty)
    #expect(service.closeCallCount == 1)
  }

  @Test("addServer with a wrong v5 token fails and saves nothing")
  func addServerV5WrongTokenFailsAndSavesNothing() async {
    let stack = makeStack()
    versionDetector.detectStub = .success(.v5)
    let service = MockPiholeAPI(url: "http://test.com", version: .v5)
    service.verifyCredentialStub = .failure(ServerError.unauthorized)
    clientFactory.buildClientStub = service
    defer { clientFactory.buildClientStub = nil }

    await #expect(throws: ServerError.unauthorized) {
      try await stack.lifecycle.addServer(label: "Old", url: "http://test.com", credential: "wrong")
    }

    #expect(stack.registry.servers.isEmpty)
    #expect(storage.credentials.isEmpty)
    #expect(service.closeCallCount == 1)
  }

  @Test("verifyCredential uses the credential probe only")
  func verifyCredentialUsesCredentialProbeOnly() async throws {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let probe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    clientFactory.buildClientStub = probe

    _ = try await stack.lifecycle.verifyCredential(id: id, credential: "fresh-password")
    #expect(probe.verifyCredentialCallCount == 1)
    #expect(probe.checkStatusCallCount == 0)
    #expect(probe.closeCallCount == 1)

    let failingProbe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    failingProbe.verifyCredentialStub = .failure(ServerError.unauthorized)
    clientFactory.buildClientStub = failingProbe

    await #expect(throws: ServerError.unauthorized) {
      try await stack.lifecycle.verifyCredential(id: id, credential: "wrong")
    }
    #expect(failingProbe.verifyCredentialCallCount == 1)
    #expect(failingProbe.checkStatusCallCount == 0)
    #expect(failingProbe.closeCallCount == 1)
  }

  @Test("verifyCredential rejects a saved server with an invalid URL before building a client")
  func verifyCredentialRejectsInvalidStoredURL() async {
    let server = ServerConfig(label: "Bad", url: "ftp://host", version: .v6)
    storage.servers = [server]
    let stack = makeStack()
    let buildsBefore = clientFactory.buildClientCallCount

    await #expect(throws: ServerError.invalidServerURL) {
      try await stack.lifecycle.verifyCredential(id: server.id, credential: "secret")
    }

    #expect(clientFactory.buildClientCallCount == buildsBefore)
  }

  @Test("loading servers starts no background work")
  func loadServersStartsNoBackgroundLogin() async {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "secret"
    let service = MockPiholeAPI(id: config.id, url: config.url, version: config.version)
    clientFactory.buildClientStub = service
    defer { clientFactory.buildClientStub = nil }

    let stack = makeStack()
    await settle()

    #expect(stack.registry.servers.count == 1)
    #expect(service.checkStatusCallCount == 0)
    #expect(service.verifyCredentialCallCount == 0)
    #expect(service.setBlockingCallCount == 0)
    #expect(service.getRecentBlockedCallCount == 0)
    #expect(service.getQuerySummaryCallCount == 0)
    #expect(service.refreshBlocklistsCallCount == 0)
    #expect(service.addDomainCallCount == 0)
    #expect(service.deleteDomainCallCount == 0)
    #expect(service.getDomainsCallCount == 0)
    #expect(service.getDomainCallCount == 0)
    #expect(service.closeCallCount == 0)
  }

  @Test("loadServers builds a service even without a stored credential")
  func loadServersBuildsServiceWithoutCredential() {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]

    _ = makeStack()

    #expect(clientFactory.buildClientCallCount == 1, "service must be built so the UI can offer re-auth")
    #expect(clientFactory.buildClientLastCredential?.isEmpty == true, "an absent credential becomes an empty one")
  }

  @Test("loadServers builds a service with an empty credential when the read throws")
  func loadServersBuildsServiceWhenCredentialReadThrows() {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "stored"
    storage.readCredentialStub = .failure(ServerError.unknown("keychain unreadable"))

    _ = makeStack()

    #expect(clientFactory.buildClientCallCount == 1)
    #expect(
      clientFactory.buildClientLastCredential?.isEmpty == true,
      "an unreadable credential still yields a service so the UI can offer re-authentication")
  }

  @Test("update server with the same credential still swaps and invalidates the connection")
  func updateServerWithSameCredentialSwapsAndInvalidates() {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let buildsBefore = clientFactory.buildClientCallCount
    let revisionBefore = stack.registry.servers.first?.connectionRevision
    #expect(buildsBefore == 1, "loadServers built the service")

    stack.lifecycle.updateServer(id: id, label: "Test", url: "http://test.com", credential: "old-password")

    #expect(
      clientFactory.buildClientCallCount == buildsBefore + 1,
      "an explicit credential is an edit even when the strings compare equal")
    #expect(stack.registry.servers.first?.connectionRevision != revisionBefore)
    #expect(storage.credentials[id] == "old-password")
  }

  @Test("update server with empty credential clears the stored credential")
  func updateServerWithEmptyCredentialClears() {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }
    #expect(storage.credentials[id] == "old-password")
    let buildsBefore = clientFactory.buildClientCallCount
    #expect(buildsBefore == 1, "loadServers built the service")

    stack.lifecycle.updateServer(id: id, label: "Test", url: "http://test.com", credential: "")

    #expect(
      storage.credentials[id] == nil,
      "clearing the credential removes it from the keychain"
    )
    #expect(
      clientFactory.buildClientCallCount == buildsBefore + 1, "credential change swaps the client")
    #expect(storage.deleteCredentialLastServerID == id)
  }

  @Test("update server with a nil credential leaves the stored credential untouched")
  func updateServerWithNilCredentialLeavesCredential() {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let savesBefore = storage.saveCredentialCallCount
    let deletesBefore = storage.deleteCredentialCallCount

    stack.lifecycle.updateServer(id: id, label: "Renamed", url: "http://test.com", credential: nil)

    #expect(storage.credentials[id] == "old-password")
    #expect(storage.saveCredentialCallCount == savesBefore)
    #expect(storage.deleteCredentialCallCount == deletesBefore)
    #expect(stack.registry.servers.first?.label == "Renamed")
    #expect(storage.servers.first?.label == "Renamed", "the label change persists")
  }

  @Test("update server with a replacement credential saves it")
  func updateServerWithReplacementCredentialSaves() {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }

    stack.lifecycle.updateServer(id: id, label: "Test", url: "http://test.com", credential: "replacement")

    #expect(storage.credentials[id] == "replacement")
    #expect(storage.saveCredentialLastArgs?.credential == "replacement")
    #expect(storage.saveCredentialLastArgs?.serverID == id)
  }

  @Test("update server with changed credential swaps the connection")
  func updateServerWithChangedCredentialSwapsConnection() async {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let buildsBefore = clientFactory.buildClientCallCount
    #expect(buildsBefore == 1, "loadServers built the client")
    let handle = stack.registry.handle(for: id)
    #expect(handle != nil)

    var replacement: (any DNSControlClient)?
    clientFactory.buildClientHandler = { config in
      #expect(storage.credentials[id] == "old-password", "build the replacement client before persisting")
      let client = MockPiholeAPI(id: config.id, url: config.url, version: config.version)
      replacement = client
      return client
    }
    #expect(stack.lifecycle.updateServer(id: id, label: "Test", url: "http://test.com", credential: "new-password"))
    #expect(
      clientFactory.buildClientCallCount == buildsBefore + 1,
      "an explicit credential builds one replacement client")
    #expect(storage.credentials[id] == "new-password")
    #expect(stack.registry.handle(for: id)?.connection === handle?.connection, "the registry keeps the same connection")
    #expect(stack.registry.handle(for: id)?.unblocks === handle?.unblocks, "the coordinator is untouched")
    let installed = await handle?.connection.withClient { $0 }
    #expect(installed === replacement, "the handle points at the new client")
  }

  @Test("update server without a built service saves the credential and configuration")
  func updateServerWithoutServicePersists() {
    let config = ServerConfig(label: "Loose", url: "not a url", version: .v5)
    storage.servers = [config]
    let stack = makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      versionDetector: versionDetector,
      start: false
    )

    stack.lifecycle.updateServer(id: config.id, label: "Loose Renamed", url: "http://loose.local", credential: "saved")

    #expect(storage.credentials[config.id] == "saved")
    #expect(storage.servers.first?.label == "Loose Renamed")
    #expect(storage.servers.first?.id == config.id)
  }

  @Test("a credential read failure while attaching a new handle changes nothing")
  func credentialReadFailureDuringAttachChangesNothing() {
    let config = ServerConfig(label: "Loose", icon: "star", url: "not a url", version: .v5)
    let revision = config.connectionRevision
    let stack = makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      versionDetector: versionDetector,
      start: false
    )
    storage.servers = [config]
    storage.credentials[config.id] = "stored"
    storage.readCredentialStub = .failure(ServerError.unknown("keychain unavailable"))

    let updated = stack.lifecycle.updateServer(
      id: config.id, label: "Renamed", url: "http://new.local", credential: nil)

    #expect(updated == false)
    #expect(clientFactory.buildClientCallCount == 0, "no handle may be built")
    #expect(stack.registry.handle(for: config.id) == nil, "no handle may be attached")
    #expect(stack.registry.servers.first?.label == "Loose")
    #expect(stack.registry.servers.first?.url == "not a url")
    #expect(stack.registry.servers.first?.connectionRevision == revision)
    #expect(storage.servers.first?.label == "Loose")
    #expect(storage.servers.first?.url == "not a url")
    #expect(storage.saveServersCallCount == 0)
    #expect(storage.credentials[config.id] == "stored")
    #expect(storage.saveCredentialCallCount == 0)
    #expect(storage.deleteCredentialCallCount == 0)
  }

  @Test("addServer forwards the credential and saves the configuration")
  func addServerForwardsCredentialAndSaves() async throws {
    let stack = makeStack()

    try await stack.lifecycle.addServer(label: "Test", url: "http://test.com", credential: "secret")

    #expect(clientFactory.buildClientLastCredential == "secret")
    #expect(storage.servers.count == 1)
  }

  @Test("delete server removes the configuration and its credential")
  func deleteServerRemovesConfigurationAndCredential() {
    let server = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [server]
    storage.credentials[server.id] = "secret"
    let stack = makeStack()

    stack.lifecycle.deleteServer(id: server.id)

    #expect(storage.servers.isEmpty)
    #expect(storage.credentials[server.id] == nil)
  }

  @Test("verifyCredential builds a bare client with the probe credential")
  func verifyCredentialBuildsBareClient() async throws {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let probe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    clientFactory.buildClientStub = probe

    _ = try await stack.lifecycle.verifyCredential(id: id, credential: "fresh-password")

    #expect(clientFactory.buildClientCallCount == 2, "start and the probe build bare clients")
    #expect(clientFactory.buildClientLastCredential == "fresh-password")
    #expect(clientFactory.buildClientLastConfig?.id == id)
    #expect(probe.verifyCredentialCallCount == 1)
    #expect(probe.closeCallCount == 1)
  }

  @Test("delete keeps the connection when credential cleanup fails")
  func deleteCredentialFailureKeepsConnectionForRetry() {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }
    storage.deleteCredentialStub = .failure(ServerError.unknown("keychain unavailable"))

    #expect(stack.lifecycle.deleteServer(id: id) == false)

    #expect(storage.deleteCredentialCallCount > 0)
    #expect(stack.registry.servers.map(\.id) == [id])
    #expect(storage.servers.map(\.id) == [id], "the UUID stays saved for cleanup retry")
    #expect(
      storage.credentials[id] == "old-password",
      "a failed credential delete keeps the stored credential")
  }

  @Test("verifyCredential succeeds and closes the probe service")
  func verifyCredentialSucceeds() async throws {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let probe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    clientFactory.buildClientStub = probe

    let result = try await stack.lifecycle.verifyCredential(id: id, credential: "fresh-password")
    #expect(result == false, "a real credential on a protected server reports password-protected")
    #expect(probe.verifyCredentialCallCount == 1)
    #expect(probe.checkStatusCallCount == 0)
    #expect(probe.closeCallCount == 1)
  }

  @Test("verifyCredential succeeds with an empty credential (password-less)")
  func verifyCredentialWithEmptyCredential() async throws {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let probe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    probe.isPasswordless = true
    clientFactory.buildClientStub = probe

    let result = try await stack.lifecycle.verifyCredential(id: id, credential: "")
    #expect(result == true, "a password-less server must report password-less")
    #expect(probe.verifyCredentialCallCount == 1)
    #expect(probe.checkStatusCallCount == 0)
    #expect(probe.closeCallCount == 1)
  }

  @Test("verifyCredential throws on invalid credentials")
  func verifyCredentialThrowsOnInvalid() async {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let probe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    probe.verifyCredentialStub = .failure(ServerError.invalidCredentials)
    clientFactory.buildClientStub = probe

    await #expect(throws: ServerError.self) {
      try await stack.lifecycle.verifyCredential(id: id, credential: "wrong")
    }
  }

  @Test("verifyCredential closes the probe even when the probe fails mid-way")
  func verifyCredentialClosesOnProbeFailure() async {
    let stack = makeLoadedStack()
    guard let id = stack.registry.servers.first?.id else {
      Issue.record("No server")
      return
    }
    // A failed credential probe must still close the probe.
    let probe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    probe.verifyCredentialStub = .failure(ServerError.network("blip"))
    clientFactory.buildClientStub = probe

    await #expect(throws: ServerError.self) {
      try await stack.lifecycle.verifyCredential(id: id, credential: "fresh-password")
    }
    #expect(probe.closeCallCount == 1, "probe must not leak a session")
  }

  @Test("failed credential writes keep the live connection and publish no changes", arguments: ["replacement", ""])
  func failedCredentialWriteKeepsLiveConnection(credential: String) async throws {
    let revision = UUID()
    let config = ServerConfig(
      label: "Original", icon: "house", url: "http://test.com", version: .v6, connectionRevision: revision)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let original = MockPiholeAPI(id: config.id, url: config.url, version: config.version)
    clientFactory.buildClientStub = original
    var changes = 0
    let stack = makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      versionDetector: versionDetector,
      persistentChangeHandler: { changes += 1 }
    )
    clientFactory.buildClientStub = nil
    let failure = ServerError.unknown("keychain unavailable")
    storage.saveCredentialStub = .failure(failure)
    storage.deleteCredentialStub = .failure(failure)

    let updated = stack.lifecycle.updateServer(
      id: config.id,
      label: "Renamed",
      icon: "moon",
      url: "http://changed.com",
      credential: credential,
      kind: .pihole(.v6)
    )
    await settle()

    #expect(!updated)

    #expect(storage.credentials[config.id] == "old-password")
    #expect(storage.saveServersCallCount == 0)
    #expect(storage.servers.first?.label == config.label)
    #expect(storage.servers.first?.icon == config.icon)
    #expect(storage.servers.first?.hasSameConnection(as: config) == true)
    #expect(stack.registry.servers.first?.label == config.label)
    #expect(stack.registry.servers.first?.icon == config.icon)
    #expect(stack.registry.servers.first?.hasSameConnection(as: config) == true)
    #expect(clientFactory.buildClientCallCount == 2, "start plus the discarded replacement client")
    #expect(original.closeCallCount == 0)
    #expect(changes == 0)
    _ = await stack.operations.checkServer(id: config.id)
    #expect(original.checkStatusCallCount == 1)
  }

  @Test("failed credential writes also reject edits without a live service", arguments: ["replacement", ""])
  func failedCredentialWriteWithoutLiveService(credential: String) async {
    let config = ServerConfig(label: "Original", url: "not a url", version: .v6, connectionRevision: UUID())
    var changes = 0
    let stack = makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      versionDetector: versionDetector,
      persistentChangeHandler: { changes += 1 },
      start: false
    )
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let built = MockPiholeAPI(url: "http://test.com", version: .v6)
    clientFactory.buildClientStub = built
    let failure = ServerError.unknown("keychain unavailable")
    storage.saveCredentialStub = .failure(failure)
    storage.deleteCredentialStub = .failure(failure)

    let updated = stack.lifecycle.updateServer(
      id: config.id, label: "Renamed", url: "http://changed.com", credential: credential)
    await settle()

    #expect(!updated)
    #expect(storage.credentials[config.id] == "old-password")
    #expect(storage.saveServersCallCount == 0)
    #expect(storage.servers.first?.label == config.label)
    #expect(stack.registry.servers.first?.label == config.label)
    #expect(stack.registry.servers.first?.hasSameConnection(as: config) == true)
    #expect(clientFactory.buildClientCallCount == 0, "a failed save must not build a service")
    #expect(built.closeCallCount == 0)
    #expect(changes == 0)
  }

  // MARK: - Lifecycle start

  @Test("A lifecycle has no side effects before start")
  func noSideEffectsBeforeStart() {
    let stack = makeStack(start: false)

    #expect(storage.loadServersCallCount == 0)
    #expect(storage.readCredentialCallCount == 0)
    #expect(storage.saveServersCallCount == 0)
    #expect(storage.saveCredentialCallCount == 0)
    #expect(storage.deleteCredentialCallCount == 0)
    #expect(stack.registry.servers.isEmpty)
  }

  @Test("start is idempotent and sends no requests")
  func startIsIdempotentAndSendsNoRequests() {
    let first = ServerConfig(label: "A", url: "http://a.local", version: .v6)
    let second = ServerConfig(label: "B", url: "http://b.local", version: .v6)
    storage.servers = [first, second]
    var builtServices: [MockPiholeAPI] = []
    clientFactory.buildClientHandler = { config in
      let service = MockPiholeAPI(id: config.id, url: config.url, version: config.version)
      builtServices.append(service)
      return service
    }

    let stack = makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      versionDetector: versionDetector
    )
    stack.lifecycle.start()
    stack.lifecycle.start()

    #expect(clientFactory.buildClientCallCount == 2, "a second start must not rebuild a handle")
    #expect(builtServices.count == 2)
    for service in builtServices {
      #expect(service.checkStatusCallCount == 0)
      #expect(service.setBlockingCallCount == 0)
      #expect(service.getRecentBlockedCallCount == 0)
      #expect(service.getQuerySummaryCallCount == 0)
      #expect(service.refreshBlocklistsCallCount == 0)
      #expect(service.addDomainCallCount == 0)
      #expect(service.deleteDomainCallCount == 0)
      #expect(service.getDomainsCallCount == 0)
      #expect(service.getDomainCallCount == 0)
      #expect(service.closeCallCount == 0)
    }
  }

  @Test("start after add changes nothing")
  func startAfterAddChangesNothing() async throws {
    let first = ServerConfig(label: "A", url: "http://a.local", version: .v6)
    storage.servers = [first]
    let stack = makeStack()
    let firstHandle = stack.registry.handle(for: first.id)

    try await stack.lifecycle.addServer(label: "B", url: "http://b.local", credential: "")
    let second = try #require(stack.registry.servers.last)
    let secondHandle = stack.registry.handle(for: second.id)

    stack.lifecycle.start()

    #expect(stack.registry.servers.count == 2)
    #expect(stack.registry.handle(for: first.id)?.connection === firstHandle?.connection)
    #expect(stack.registry.handle(for: second.id)?.connection === secondHandle?.connection)
    #expect(clientFactory.buildClientCallCount == 2)
  }

  @Test("edit revives a server without a handle")
  func editRevivesServerWithoutHandle() async {
    let config = ServerConfig(label: "Broken", url: "not a url", version: .v6)
    storage.servers = [config]
    let stack = makeStack()
    #expect(stack.registry.handle(for: config.id) == nil)

    #expect(stack.lifecycle.updateServer(id: config.id, label: nil, url: "http://ok.local", credential: nil))
    #expect(stack.registry.handle(for: config.id) != nil)
    #expect(clientFactory.buildClientCallCount == 1)
    let status = await stack.operations.getBlockingStatus(scope: .server(config.id))
    #expect(status[config.id] == .success(.enabled))

    #expect(stack.lifecycle.updateServer(id: config.id, label: nil, url: "also bad", credential: nil) == false)
    #expect(stack.registry.servers.first?.url == "http://ok.local")
  }

  @Test("edit revives a server without a handle and builds nothing when the credential save fails")
  func editRevivesServerWithoutHandleSkipsBuildOnCredentialFailure() {
    let config = ServerConfig(label: "Broken", url: "not a url", version: .v6)
    storage.servers = [config]
    let stack = makeStack()
    let service = MockPiholeAPI(url: "http://ok.local", version: .v6)
    clientFactory.buildClientStub = service
    storage.saveCredentialStub = .failure(ServerError.unknown("keychain unavailable"))

    let updated = stack.lifecycle.updateServer(
      id: config.id, label: nil, url: "http://ok.local", credential: "secret")

    #expect(updated == false)
    #expect(stack.registry.handle(for: config.id) == nil)
    #expect(stack.registry.servers.first?.url == "not a url")
    #expect(clientFactory.buildClientCallCount == 0, "a failed save must not build a handle")
    #expect(service.closeCallCount == 0)
  }

  @Test("a failed build after a successful save restores the previous credential")
  func failedBuildRestoresPreviousCredential() {
    let config = ServerConfig(label: "Broken", url: "not a url", version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let stack = makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      versionDetector: versionDetector,
      start: false
    )
    clientFactory.buildClientError = ServerError.unknown("build failed")

    let updated = stack.lifecycle.updateServer(
      id: config.id, label: nil, url: "http://ok.local", credential: "new-password")

    #expect(updated == false)
    #expect(storage.credentials[config.id] == "old-password")
    #expect(storage.saveServersCallCount == 0)
    #expect(stack.registry.servers.first?.url == "not a url")
    #expect(stack.registry.handle(for: config.id) == nil)
    #expect(storage.saveCredentialCallCount == 2, "the save and its rollback")
  }

  @Test("a failed credential save builds no handle and leaves saved temporary unblocks untouched")
  func failedCredentialSaveLeavesSavedUnblocksUntouched() {
    let tempStore = MockTempUnblockStore()
    let config = ServerConfig(label: "Broken", url: "not a url", version: .v5)
    storage.servers = [config]
    let record = TempUnblockRecord(
      domain: "tracker.com", uuid: "uuid-discarded", startDateUTC: Date(), durationSeconds: 3600)
    tempStore.saveTemporaryUnblocks([record], for: config.id)
    let savesBefore = tempStore.saveTemporaryUnblocksCallCount

    let sessionFactory = MockURLSessionFactory()
    let clientFactory = ConcreteDNSClientFactory(
      authSessionFactory: MockAuthSessionFactory()
    )
    let stack = makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      versionDetector: versionDetector,
      urlSessionFactory: sessionFactory,
      tempUnblockStore: tempStore
    )
    #expect(stack.registry.handle(for: config.id) == nil)
    storage.saveCredentialStub = .failure(ServerError.unknown("keychain unavailable"))

    let updated = stack.lifecycle.updateServer(
      id: config.id, label: nil, url: "http://live.local", credential: "secret")

    #expect(updated == false)
    #expect(sessionFactory.makeSessionCallCount == 0, "a failed save must not build a handle")
    #expect(tempStore.loadTemporaryUnblocksCallCount == 0, "the coordinator must not be built")
    #expect(tempStore.saveTemporaryUnblocksCallCount == savesBefore)
    #expect(tempStore.temporaryUnblocks[config.id] == [record])
  }

  @Test("addServer starts the lifecycle before it reads the saved servers")
  func addServerStartsLifecycleFirst() async throws {
    let saved = ServerConfig(label: "Saved", url: "http://saved.local", version: .v6)
    storage.servers = [saved]
    let stack = makeStack(start: false)

    try await stack.lifecycle.addServer(label: "New", url: "http://new.local", credential: "")

    let added = try #require(stack.registry.servers.last)
    #expect(stack.registry.servers.map(\.id) == [saved.id, added.id])
    #expect(stack.registry.servers.count == 2)
    #expect(storage.servers.count == 2, "the saved list must keep both servers")
    #expect(storage.servers.first?.id == saved.id)
  }

  @Test("closeAll during an in-flight add rejects the add and closes the candidate")
  func closeAllDuringAddRejectsAdd() async {
    var changes = 0
    let stack = makeServerStack(
      connections: storage,
      clientFactory: clientFactory,
      versionDetector: versionDetector,
      persistentChangeHandler: { changes += 1 }
    )
    let gate = CallGate()
    let candidate = MockPiholeAPI(url: "http://new.local", version: .v6)
    candidate.verifyCredentialHandler = {
      await gate.wait()
    }
    clientFactory.buildClientStub = candidate
    defer { gate.releaseAll() }

    let add = Task {
      try await stack.lifecycle.addServer(label: "New", url: "http://new.local", credential: "secret")
    }
    await waitUntil { gate.waitingCount == 1 }

    await stack.lifecycle.closeAll()
    gate.releaseAll()

    let error = await #expect(throws: HoleberryError.self) {
      try await add.value
    }
    await settle()

    #expect(error == .storageUnavailable)
    #expect(candidate.verifyCredentialCallCount == 1)
    #expect(candidate.checkStatusCallCount == 0)
    #expect(candidate.closeCallCount == 1, "the half-added service must close")
    #expect(stack.registry.servers.isEmpty)
    #expect(stack.registry.snapshot(.all).isEmpty, "no handle may be attached")
    #expect(storage.servers.isEmpty)
    #expect(storage.saveServersCallCount == 0)
    #expect(storage.credentials.isEmpty)
    #expect(storage.saveCredentialCallCount == 0)
    #expect(changes == 0)
  }

  @Test("closeAll during version detection rejects the add before building a service")
  func closeAllDuringVersionDetectionRejectsAddBeforeBuild() async {
    let stack = makeStack()
    let buildsBefore = clientFactory.buildClientCallCount
    #expect(buildsBefore == 0, "the empty stack builds nothing at start")
    let gate = CallGate()
    versionDetector.detectHandler = {
      await gate.wait()
      return .v6
    }
    defer { gate.releaseAll() }

    let add = Task {
      try await stack.lifecycle.addServer(label: "New", url: "http://new.local", credential: "secret")
    }
    await waitUntil { gate.waitingCount == 1 }

    await stack.lifecycle.closeAll()
    gate.releaseAll()

    let error = await #expect(throws: HoleberryError.self) {
      try await add.value
    }
    await settle()

    #expect(error == .storageUnavailable)
    #expect(clientFactory.buildClientCallCount == buildsBefore, "shutdown must win before the service build")
    #expect(clientFactory.buildClientCallCount == 0)
    #expect(stack.registry.servers.isEmpty)
    #expect(stack.registry.snapshot(.all).isEmpty, "no handle may be attached")
    #expect(storage.servers.isEmpty)
    #expect(storage.saveServersCallCount == 0)
    #expect(storage.credentials.isEmpty)
    #expect(storage.saveCredentialCallCount == 0)
  }

  @Test("overlapping closeAll calls wait for the same drain")
  func overlappingCloseAllWaitsForDrain() async {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]
    let service = MockPiholeAPI(id: config.id, url: config.url, version: config.version)
    clientFactory.buildClientStub = service
    defer { clientFactory.buildClientStub = nil }
    let stack = makeStack()
    #expect(clientFactory.buildClientCallCount == 1, "start built the one handle")

    let closeGate = CallGate()
    service.closeHandler = {
      await closeGate.wait()
    }
    defer { closeGate.releaseAll() }

    let firstFinished = CompletionFlag()
    let first = Task {
      await stack.lifecycle.closeAll()
      firstFinished.isSet = true
    }
    await waitUntil { closeGate.waitingCount == 1 }

    let secondStarted = CompletionFlag()
    let secondFinished = CompletionFlag()
    let second = Task {
      secondStarted.isSet = true
      await stack.lifecycle.closeAll()
      secondFinished.isSet = true
    }
    await waitUntil { secondStarted.isSet }
    await settle()
    #expect(
      secondFinished.isSet == false,
      "an overlapping closeAll must wait for the first call's drain")

    closeGate.releaseAll()
    await first.value
    await second.value

    #expect(firstFinished.isSet)
    #expect(secondFinished.isSet)
    #expect(service.closeCallCount == 1, "the handle closes exactly once")
  }

  @Test("cancelling closeAll cancels the shared drain")
  func cancellingCloseAllCancelsDrain() async {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]
    let service = MockPiholeAPI(id: config.id, url: config.url, version: config.version)
    clientFactory.buildClientStub = service
    defer { clientFactory.buildClientStub = nil }
    let stack = makeStack()

    let closeGate = CallGate()
    defer { closeGate.releaseAll() }
    let closeObservedCancellation = CompletionFlag()
    service.closeHandler = {
      await withTaskCancellationHandler {
        await closeGate.wait()
      } onCancel: {
        Task { @MainActor in
          closeObservedCancellation.isSet = true
          closeGate.releaseAll()
        }
      }
    }

    let closeAllFinished = CompletionFlag()
    let closeAll = Task {
      await stack.lifecycle.closeAll()
      closeAllFinished.isSet = true
    }
    await waitUntil { closeGate.waitingCount == 1 }

    closeAll.cancel()
    await waitUntil { closeAllFinished.isSet }

    #expect(closeAllFinished.isSet)
    #expect(closeObservedCancellation.isSet, "the drain must observe the caller's cancellation")
    #expect(closeGate.waitingCount == 0)
    #expect(service.closeCallCount == 1)
  }

  @Test("a close that ignores cancellation does not hold closeAll past a hard deadline", .timeLimit(.minutes(1)))
  func closeAllThatIgnoresCancellationEndsAtDeadline() async {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]
    let service = MockPiholeAPI(id: config.id, url: config.url, version: config.version)
    clientFactory.buildClientStub = service
    defer { clientFactory.buildClientStub = nil }
    let stack = makeStack()

    let closeGate = CallGate()
    service.closeHandler = { await closeGate.wait() }
    defer { closeGate.releaseAll() }
    let sleeper = SleepRecorder()
    defer { sleeper.cancelAll() }
    let returned = CompletionFlag()
    var result: Bool?
    let run = Task {
      result = await runWithHardDeadline(seconds: 5, sleep: sleeper.sleep) {
        await stack.lifecycle.closeAll()
      }
      returned.isSet = true
    }
    let timer = await sleeper.nextSleep()
    await waitUntil { closeGate.waitingCount == 1 }
    timer.resume()
    await waitUntil { returned.isSet }
    #expect(result == false)
    #expect(closeGate.waitingCount == 1)
    #expect(service.closeCallCount == 1)
    closeGate.releaseAll()
    await run.value
  }

  @Test("concurrent adds cannot exceed the limit")
  func concurrentAddsCannotExceedLimit() async throws {
    let first = ServerConfig(label: "A", url: "http://a.local", version: .v6)
    storage.servers = [first]
    let gate = CallGate()
    versionDetector.detectHandler = {
      // Park only the first add. If the slot guard is broken, the over-limit
      // add reaches detection and fails the expectations instead of hanging.
      if versionDetector.detectCallCount == 1 {
        await gate.wait()
      }
      return .v6
    }
    let stack = makeStack()
    defer { gate.releaseAll() }

    let firstAdd = Task {
      try await stack.lifecycle.addServer(label: "B", url: "http://b.local", credential: "")
    }
    await waitUntil { gate.waitingCount == 1 }
    try #require(gate.waitingCount == 1, "the first add must be parked in version detection")

    let error = await #expect(throws: HoleberryError.self) {
      try await stack.lifecycle.addServer(label: "C", url: "http://c.local", credential: "")
    }
    #expect(error == .maxServersReached(max: 2))

    gate.releaseAll()
    try await firstAdd.value
    #expect(stack.registry.servers.count == 2)
  }

  @Test("a failed add releases its reserved slot")
  func failedAddReleasesReservedSlot() async throws {
    let first = ServerConfig(label: "A", url: "http://a.local", version: .v6)
    storage.servers = [first]
    let stack = makeStack()
    let failing = MockPiholeAPI(url: "http://b.local", version: .v6)
    failing.verifyCredentialStub = .failure(ServerError.invalidCredentials)
    clientFactory.buildClientStub = failing

    await #expect(throws: ServerError.invalidCredentials) {
      try await stack.lifecycle.addServer(label: "B", url: "http://b.local", credential: "secret")
    }

    clientFactory.buildClientStub = nil
    try await stack.lifecycle.addServer(label: "C", url: "http://c.local", credential: "")
    #expect(stack.registry.servers.count == 2)
  }

  // MARK: - Storage integration

  @Test("update and save preserve icons and order across reloads")
  func updatePreservesIconAndOrder() throws {
    let suite = TestDefaults.makeSuite()
    let keychain = MockKeychainManager()
    let first = ServerConfig(label: "A", icon: "star", url: "http://a.local", version: .v6)
    let second = ServerConfig(label: "B", icon: "bolt", url: "http://b.local", version: .v6)
    Defaults[.servers(suite: suite)] = [first, second]
    try keychain.saveCredential("a-secret", for: first.id)
    try keychain.saveCredential("b-secret", for: second.id)
    let storage = makeTestConnectionStore(sharedData: suite, keychain: keychain)
    let factory = MockDNSClientFactory()
    factory.buildClientHandler = { config in
      MockPiholeAPI(id: config.id, url: config.url, version: config.version)
    }
    let stack = makeServerStack(connections: storage, clientFactory: factory)
    let buildsBefore = factory.buildClientCallCount

    stack.lifecycle.updateServer(
      id: second.id, label: "B2", icon: "moon", url: "http://b2.local", credential: nil)

    #expect(
      factory.buildClientCallCount == buildsBefore + 1,
      "an edit builds only the replacement client")
    #expect(factory.buildClientLastCredential == "b-secret", "nil means no credential change")

    #expect(stack.registry.servers.map(\.id) == [first.id, second.id], "update keeps the stored order")
    #expect(stack.registry.servers.first?.icon == "star", "the untouched server keeps its icon")
    #expect(stack.registry.servers.last?.label == "B2")
    #expect(stack.registry.servers.last?.icon == "moon")
    #expect(stack.registry.servers.last?.url == "http://b2.local")

    let persisted = storage.loadServers()
    #expect(persisted.map(\.id) == [first.id, second.id])
    #expect(persisted.first?.icon == "star")
    #expect(persisted.last?.label == "B2")
    #expect(persisted.last?.icon == "moon")
    #expect(persisted.last?.url == "http://b2.local")

    // A relaunch over the same backing stores sees the saved order and fields.
    let relaunched = makeServerStack(
      connections: makeTestConnectionStore(sharedData: suite, keychain: keychain),
      clientFactory: factory
    )
    #expect(relaunched.registry.servers.map(\.id) == [first.id, second.id])
    #expect(relaunched.registry.servers.first?.icon == "star")
    #expect(relaunched.registry.servers.last?.label == "B2")
    #expect(relaunched.registry.servers.last?.icon == "moon")
    #expect(relaunched.registry.servers.last?.url == "http://b2.local")
  }
}
