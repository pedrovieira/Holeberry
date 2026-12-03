import Defaults
import Foundation
import HoleberryCoreTestSupport
import Testing

@testable import HoleberryCore

@MainActor
@Suite("PiholeServerManager CRUD")
struct PiholeServerManagerCRUDTests {
  private let storage = MockConnectionStore()
  private let mockServiceFactory = MockPiholeServiceFactory()
  private let mockVersionDetector = MockPiholeVersionDetector()

  private func makeManager() -> PiholeServerManager {
    PiholeServerManager(
      connectionStore: storage,
      serviceFactory: mockServiceFactory,
      versionDetector: mockVersionDetector,
      urlSessionFactory: MockURLSessionFactory()
    )
  }

  @Test("starts empty")
  func startsEmpty() {
    let manager = makeManager()
    #expect(manager.servers.isEmpty)
  }

  @Test("delete server removes it")
  func deleteServer() {
    let manager = makeManager()
    let server = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    manager.servers = [server]
    let id = manager.servers[0].id
    manager.deleteServer(id: id)
    #expect(manager.servers.isEmpty)
  }

  @Test("update server changes properties")
  func updateServer() {
    let manager = makeManager()
    let server = ServerConfig(label: "Old", url: "http://old.com", version: .v6)
    manager.servers = [server]
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }

    manager.updateServer(id: id, label: "New", url: "http://new.com", credential: nil)
    #expect(manager.servers[0].label == "New")
    #expect(manager.servers[0].url == "http://new.com")
  }

  @Test("update server with credential saves to keychain")
  func updateServerWithCredential() {
    let manager = makeManager()
    let server = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    manager.servers = [server]
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }

    manager.updateServer(id: id, label: "Updated", url: "http://test.com", credential: "new-password")
    #expect(storage.credentials[id] == "new-password")
  }

  @Test("updateServer rejects an invalid URL before any state or persistence change")
  func updateServerRejectsInvalidURL() {
    let manager = makeManagerWithLoadedService()
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let savesBefore = storage.saveServersCallCount
    let credentialSavesBefore = storage.saveCredentialCallCount
    let credentialDeletesBefore = storage.deleteCredentialCallCount
    let revisionBefore = manager.servers.first?.connectionRevision

    let updated = manager.updateServer(
      id: id, label: "Changed", url: "ftp://host", credential: "new-password")

    #expect(updated == false)
    #expect(manager.servers.first?.url == "http://test.com")
    #expect(manager.servers.first?.connectionRevision == revisionBefore)
    #expect(storage.credentials[id] == "old-password")
    #expect(storage.saveServersCallCount == savesBefore)
    #expect(storage.saveCredentialCallCount == credentialSavesBefore)
    #expect(storage.deleteCredentialCallCount == credentialDeletesBefore)
  }

  @Test("updateServer normalizes a pasted admin URL and reconnects to the base")
  func updateServerNormalizesAdminURLAndReconnects() {
    let config = ServerConfig(label: "Old", url: "http://old.hole", version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let manager = PiholeServerManager(
      connectionStore: storage,
      serviceFactory: mockServiceFactory,
      versionDetector: mockVersionDetector,
      urlSessionFactory: MockURLSessionFactory()
    )
    let buildsBefore = mockServiceFactory.buildClientCallCount

    let updated = manager.updateServer(
      id: config.id, label: "Old", url: "http://new.hole/admin/settings/dhcp", credential: nil)

    #expect(updated)
    #expect(manager.servers.first?.url == "http://new.hole")
    #expect(storage.servers.first?.url == "http://new.hole")
    #expect(
      mockServiceFactory.buildClientCallCount == buildsBefore + 1,
      "a new base URL builds a replacement client")
    #expect(
      mockServiceFactory.buildClientLastConfig?.url == "http://new.hole",
      "the replacement client uses the normalized base URL")
  }

  @Test("updateServer treats a pasted admin URL of the same base as unchanged")
  func updateServerSameBaseAdminURLDoesNotReconnect() {
    let config = ServerConfig(label: "Home", url: "http://pi.hole", version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let manager = PiholeServerManager(
      connectionStore: storage,
      serviceFactory: mockServiceFactory,
      versionDetector: mockVersionDetector,
      urlSessionFactory: MockURLSessionFactory()
    )
    let buildsBefore = mockServiceFactory.buildClientCallCount

    let updated = manager.updateServer(
      id: config.id, label: "Home", url: "http://pi.hole/admin/settings/dhcp", credential: nil)

    #expect(updated)
    #expect(manager.servers.first?.url == "http://pi.hole")
    #expect(storage.servers.first?.url == "http://pi.hole")
    #expect(
      mockServiceFactory.buildClientCallCount == buildsBefore,
      "the pasted admin path must not count as a URL change")
  }

  @Test("updateServer keeps an unchanged stored URL verbatim")
  func updateServerKeepsLegacyURLOnLabelOnlyEdit() {
    let legacyURL = "https://proxy/admin/pihole"
    let config = ServerConfig(label: "Proxy", url: legacyURL, version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let manager = PiholeServerManager(
      connectionStore: storage,
      serviceFactory: mockServiceFactory,
      versionDetector: mockVersionDetector,
      urlSessionFactory: MockURLSessionFactory()
    )
    let buildsBefore = mockServiceFactory.buildClientCallCount

    let updated = manager.updateServer(id: config.id, label: "Renamed", url: legacyURL, credential: nil)

    #expect(updated)
    #expect(manager.servers.first?.url == legacyURL)
    #expect(storage.servers.first?.url == legacyURL)
    #expect(
      mockServiceFactory.buildClientCallCount == buildsBefore,
      "an unchanged URL must not reconnect")
  }

  @Test("updateServer keeps an unchanged stored URL verbatim on re-authentication")
  func updateServerKeepsLegacyURLOnReauthentication() {
    let legacyURL = "https://proxy/admin/pihole"
    let config = ServerConfig(label: "Proxy", url: legacyURL, version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let manager = PiholeServerManager(
      connectionStore: storage,
      serviceFactory: mockServiceFactory,
      versionDetector: mockVersionDetector,
      urlSessionFactory: MockURLSessionFactory()
    )

    let updated = manager.updateServer(id: config.id, label: "Proxy", url: legacyURL, credential: "new-password")

    #expect(updated)
    #expect(manager.servers.first?.url == legacyURL)
    #expect(storage.servers.first?.url == legacyURL)
    #expect(mockServiceFactory.buildClientCallCount == 1, "a new credential reconnects")
    #expect(
      mockServiceFactory.buildClientLastConfig?.url == legacyURL,
      "the rebuilt client keeps the unchanged stored URL")
  }

  @Test("updateServer ignores surrounding whitespace on an unchanged stored URL")
  func updateServerIgnoresSurroundingWhitespace() {
    let legacyURL = "https://proxy/admin/pihole"
    let config = ServerConfig(label: "Proxy", url: legacyURL, version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let manager = PiholeServerManager(
      connectionStore: storage,
      serviceFactory: mockServiceFactory,
      versionDetector: mockVersionDetector,
      urlSessionFactory: MockURLSessionFactory()
    )
    let buildsBefore = mockServiceFactory.buildClientCallCount

    let updated = manager.updateServer(
      id: config.id, label: "Renamed", url: "  https://proxy/admin/pihole\n", credential: nil)

    #expect(updated)
    #expect(manager.servers.first?.url == legacyURL)
    #expect(storage.servers.first?.url == legacyURL)
    #expect(
      mockServiceFactory.buildClientCallCount == buildsBefore,
      "surrounding whitespace must not reconnect")
  }

  @Test("updateServer keeps an unchanged stored URL verbatim without a loaded service")
  func updateServerKeepsLegacyURLWithoutService() {
    let legacyURL = "https://proxy/admin/pihole"
    let config = ServerConfig(label: "Proxy", url: legacyURL, version: .v5)
    let manager = makeManager()
    manager.servers = [config]

    let updated = manager.updateServer(id: config.id, label: "Renamed", url: legacyURL, credential: nil)

    #expect(updated)
    #expect(manager.servers.first?.url == legacyURL)
    #expect(storage.servers.first?.url == legacyURL)
  }

  @Test("delete server removes credential from keychain")
  func deleteServerRemovesCredential() {
    let manager = makeManager()
    let server = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    manager.servers = [server]
    let id = manager.servers[0].id
    storage.credentials[id] = "secret"
    #expect(storage.credentials[id] != nil)

    manager.deleteServer(id: id)
    #expect(manager.servers.isEmpty)
    #expect(storage.credentials[id] == nil)
  }

  @Test("max 2 servers enforced")
  func maxServersEnforced() async {
    let manager = makeManager()
    let server1 = ServerConfig(label: "A", url: "http://a.com", version: .v6)
    let server2 = ServerConfig(label: "B", url: "http://b.com", version: .v6)
    manager.servers = [server1, server2]
    let buildsBefore = mockServiceFactory.buildServiceCallCount

    let error = await #expect(throws: HoleberryError.self) {
      try await manager.addServer(label: "C", url: "http://c.com", credential: "secret")
    }

    #expect(error == .maxServersReached(max: 2))
    #expect(manager.servers.map(\.id) == [server1.id, server2.id])
    #expect(
      mockServiceFactory.buildServiceCallCount == buildsBefore,
      "the limit is enforced before any version detection or service build")
    #expect(storage.servers.isEmpty, "the rejected add persists nothing")
  }

  @Test("addServer rejects non-HTTP URLs before version detection")
  func addServerRejectsInvalidURLBeforeDetection() async {
    let manager = makeManager()
    let detectCallsBefore = mockVersionDetector.detectCallCount

    let error = await #expect(throws: PiholeError.self) {
      try await manager.addServer(label: "Bad", url: "ftp://host", credential: "secret")
    }

    #expect(error == .invalidServerURL)
    #expect(mockVersionDetector.detectCallCount == detectCallsBefore)
    #expect(manager.servers.isEmpty)
    #expect(storage.servers.isEmpty)
  }

  @Test("addServer registers server and stores credential in keychain")
  func addServerSuccess() async throws {
    let manager = makeManager()
    try await manager.addServer(label: "Test", url: "http://test.com", credential: "secret")

    #expect(manager.servers.count == 1)
    #expect(manager.servers[0].label == "Test")
    #expect(manager.servers[0].version == .v6)
    #expect(storage.credentials[manager.servers[0].id] == "secret")
    #expect(mockServiceFactory.buildServiceCallCount == 1)
  }

  @Test("addServer normalizes a pasted admin URL before detection and storage")
  func addServerNormalizesAdminURL() async throws {
    let manager = makeManager()

    try await manager.addServer(
      label: "Home", url: "http://pi.hole/admin/settings/dhcp", credential: "secret")

    #expect(manager.servers.count == 1)
    #expect(manager.servers[0].url == "http://pi.hole")
    #expect(storage.servers.first?.url == "http://pi.hole")
    #expect(
      mockVersionDetector.detectLastBaseURL?.absoluteString == "http://pi.hole",
      "version detection must use the normalized base URL")
  }

  @Test("addServer accepts an empty credential for password-less instances")
  func addServerWithEmptyCredential() async throws {
    let manager = makeManager()
    try await manager.addServer(label: "Open", url: "http://test.com", credential: "")

    #expect(manager.servers.count == 1)
    #expect(manager.servers[0].version == .v6)
    #expect(
      storage.credentials[manager.servers[0].id] == nil,
      "password-less servers store no credential in the keychain"
    )
  }

  @Test("addServer stores no credential when the server reports password-less")
  func addServerStoresNoCredentialWhenServerReportsPasswordless() async throws {
    let manager = makeManager()
    let service = MockPiholeService(url: "http://test.com", version: .v6)
    service.isPasswordless = true
    mockServiceFactory.buildServiceStub = service
    defer { mockServiceFactory.buildServiceStub = nil }

    try await manager.addServer(label: "Open", url: "http://test.com", credential: "junk")

    #expect(manager.servers.count == 1)
    #expect(
      storage.credentials[manager.servers[0].id] == nil,
      "junk credential must not be stored for password-less servers"
    )
  }

  @Test("addServer throws and leaves nothing registered when credential save fails")
  func addServerKeychainFailureLeavesNoPartialState() async {
    let manager = makeManager()
    storage.saveCredentialStub = .failure(PiholeError.unknown("keychain unavailable"))

    await #expect(throws: PiholeError.self) {
      try await manager.addServer(label: "Test", url: "http://test.com", credential: "secret")
    }
    #expect(manager.servers.isEmpty)
    #expect(storage.servers.isEmpty)
    #expect(storage.credentials.isEmpty)
  }

  @Test("addServer checks the credential with one verify call")
  func addServerChecksCredentialWithVerifyCall() async throws {
    let manager = makeManager()
    let service = MockPiholeService(url: "http://test.com", version: .v6)
    mockServiceFactory.buildServiceStub = service
    defer { mockServiceFactory.buildServiceStub = nil }

    try await manager.addServer(label: "Home", url: "http://test.com", credential: "pw")

    #expect(service.verifyCredentialCallCount == 1)
    #expect(service.checkStatusCallCount == 0)
    #expect(storage.credentials[manager.servers[0].id] == "pw")
  }

  @Test("addServer saves nothing when the credential check fails")
  func addServerCredentialFailureSavesNothing() async {
    let manager = makeManager()
    let service = MockPiholeService(url: "http://test.com", version: .v6)
    service.verifyCredentialStub = .failure(PiholeError.invalidCredentials)
    mockServiceFactory.buildServiceStub = service
    defer { mockServiceFactory.buildServiceStub = nil }

    await #expect(throws: PiholeError.invalidCredentials) {
      try await manager.addServer(label: "Home", url: "http://test.com", credential: "pw")
    }

    #expect(manager.servers.isEmpty)
    #expect(storage.credentials.isEmpty)
    #expect(service.closeCallCount == 1)
  }

  @Test("addServer with a wrong v5 token fails and saves nothing")
  func addServerV5WrongTokenFailsAndSavesNothing() async {
    let manager = makeManager()
    mockVersionDetector.detectStub = .success(.v5)
    let service = MockPiholeService(url: "http://test.com", version: .v5)
    service.verifyCredentialStub = .failure(PiholeError.unauthorized)
    mockServiceFactory.buildServiceStub = service
    defer { mockServiceFactory.buildServiceStub = nil }

    await #expect(throws: PiholeError.unauthorized) {
      try await manager.addServer(label: "Old", url: "http://test.com", credential: "wrong")
    }

    #expect(manager.servers.isEmpty)
    #expect(storage.credentials.isEmpty)
    #expect(service.closeCallCount == 1)
  }

  @Test("verifyCredential uses the credential probe only")
  func verifyCredentialUsesCredentialProbeOnly() async throws {
    let manager = makeManagerWithLoadedService()
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let probe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    mockServiceFactory.buildClientStub = probe

    _ = try await manager.verifyCredential(id: id, credential: "fresh-password")
    #expect(probe.verifyCredentialCallCount == 1)
    #expect(probe.checkStatusCallCount == 0)
    #expect(probe.closeCallCount == 1)

    let failingProbe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    failingProbe.verifyCredentialStub = .failure(PiholeError.unauthorized)
    mockServiceFactory.buildClientStub = failingProbe

    await #expect(throws: PiholeError.unauthorized) {
      try await manager.verifyCredential(id: id, credential: "wrong")
    }
    #expect(failingProbe.verifyCredentialCallCount == 1)
    #expect(failingProbe.checkStatusCallCount == 0)
    #expect(failingProbe.closeCallCount == 1)
  }

  @Test("verifyCredential rejects a saved server with an invalid URL before building a client")
  func verifyCredentialRejectsInvalidStoredURL() async {
    let manager = makeManager()
    let server = ServerConfig(label: "Bad", url: "ftp://host", version: .v6)
    manager.servers = [server]
    let buildsBefore = mockServiceFactory.buildClientCallCount

    await #expect(throws: PiholeError.invalidServerURL) {
      try await manager.verifyCredential(id: server.id, credential: "secret")
    }

    #expect(mockServiceFactory.buildClientCallCount == buildsBefore)
  }

  @Test("loading servers starts no background work")
  func loadServersStartsNoBackgroundLogin() async {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "secret"
    let service = MockPiholeService(id: config.id, url: config.url, version: config.version)
    mockServiceFactory.buildServiceStub = service
    defer { mockServiceFactory.buildServiceStub = nil }

    let manager = PiholeServerManager(
      connectionStore: storage,
      serviceFactory: mockServiceFactory,
      versionDetector: mockVersionDetector,
      urlSessionFactory: MockURLSessionFactory()
    )
    await settle()

    #expect(manager.servers.count == 1)
    #expect(service.checkStatusCallCount == 0)
    #expect(service.setBlockingCallCount == 0)
    #expect(service.getRecentBlockedCallCount == 0)
    #expect(service.getQuerySummaryCallCount == 0)
    #expect(service.updateGravityCallCount == 0)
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

    _ = makeManager()

    #expect(mockServiceFactory.buildServiceCallCount == 1, "service must be built so the UI can offer re-auth")
    #expect(mockServiceFactory.buildServiceLastCredential == "", "an absent credential becomes an empty one")
  }

  @Test("loadServers builds a service with an empty credential when the read throws")
  func loadServersBuildsServiceWhenCredentialReadThrows() {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "stored"
    storage.readCredentialStub = .failure(PiholeError.unknown("keychain unreadable"))

    _ = makeManager()

    #expect(mockServiceFactory.buildServiceCallCount == 1)
    #expect(
      mockServiceFactory.buildServiceLastCredential == "",
      "an unreadable credential still yields a service so the UI can offer re-authentication")
  }

  @Test("checkServer reports missingCredential when no credential is stored")
  func checkServerReportsMissingCredentialWhenNoneStored() async {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]

    let failingService = MockPiholeService(id: config.id, url: config.url, version: .v6)
    failingService.checkStatusStub = .failure(PiholeError.invalidCredentials)
    mockServiceFactory.buildServiceStub = failingService
    defer { mockServiceFactory.buildServiceStub = nil }

    let manager = makeManager()
    let result = await manager.checkServer(id: config.id)

    #expect(result == .failure(.missingCredential))
  }

  @Test("checkServer keeps invalidCredentials when a credential is stored")
  func checkServerKeepsInvalidCredentialsWhenStored() async {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"

    let failingService = MockPiholeService(id: config.id, url: config.url, version: .v6)
    failingService.checkStatusStub = .failure(PiholeError.invalidCredentials)
    mockServiceFactory.buildServiceStub = failingService
    defer { mockServiceFactory.buildServiceStub = nil }

    let manager = makeManager()
    let result = await manager.checkServer(id: config.id)

    #expect(result == .failure(.invalidCredentials))
  }

  private func makeManagerWithLoadedService() -> PiholeServerManager {
    let config = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    return PiholeServerManager(
      connectionStore: storage,
      serviceFactory: mockServiceFactory,
      versionDetector: mockVersionDetector,
      urlSessionFactory: MockURLSessionFactory()
    )
  }

  @Test("update server with changed credential swaps the connection")
  func updateServerWithChangedCredentialSwapsConnection() {
    let manager = makeManagerWithLoadedService()
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let buildsBefore = mockServiceFactory.buildServiceCallCount
    #expect(buildsBefore == 1, "loadServers built the service")

    mockServiceFactory.buildClientHandler = { config in
      #expect(storage.credentials[id] == "new-password", "persist before building the replacement client")
      return MockPiholeAPI(id: config.id, label: config.label, url: config.url, version: config.version)
    }
    #expect(manager.updateServer(id: id, label: "Test", url: "http://test.com", credential: "new-password"))
    #expect(mockServiceFactory.buildServiceCallCount == buildsBefore, "an edit must not rebuild the decorator")
    #expect(mockServiceFactory.buildClientCallCount == 1, "an explicit credential builds a replacement client")
    #expect(storage.credentials[id] == "new-password")
  }

  @Test("update server with the same credential still swaps and invalidates the connection")
  func updateServerWithSameCredentialSwapsAndInvalidates() {
    let manager = makeManagerWithLoadedService()
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let buildsBefore = mockServiceFactory.buildServiceCallCount
    let revisionBefore = manager.servers.first?.connectionRevision
    #expect(buildsBefore == 1, "loadServers built the service")

    manager.updateServer(id: id, label: "Test", url: "http://test.com", credential: "old-password")

    #expect(mockServiceFactory.buildServiceCallCount == buildsBefore)
    #expect(
      mockServiceFactory.buildClientCallCount == 1,
      "an explicit credential is an edit even when the strings compare equal")
    #expect(manager.servers.first?.connectionRevision != revisionBefore)
    #expect(storage.credentials[id] == "old-password")
  }

  @Test("update server with empty credential clears the stored credential")
  func updateServerWithEmptyCredentialClears() {
    let manager = makeManagerWithLoadedService()
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }
    #expect(storage.credentials[id] == "old-password")
    let buildsBefore = mockServiceFactory.buildServiceCallCount
    #expect(buildsBefore == 1, "loadServers built the service")

    manager.updateServer(id: id, label: "Test", url: "http://test.com", credential: "")

    #expect(
      storage.credentials[id] == nil,
      "clearing the credential removes it from the keychain"
    )
    #expect(mockServiceFactory.buildServiceCallCount == buildsBefore)
    #expect(mockServiceFactory.buildClientCallCount == 1, "credential change swaps the client")
    #expect(storage.deleteCredentialLastServerID == id)
  }

  @Test("update server with a nil credential leaves the stored credential untouched")
  func updateServerWithNilCredentialLeavesCredential() {
    let manager = makeManagerWithLoadedService()
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let savesBefore = storage.saveCredentialCallCount
    let deletesBefore = storage.deleteCredentialCallCount

    manager.updateServer(id: id, label: "Renamed", url: "http://test.com", credential: nil)

    #expect(storage.credentials[id] == "old-password")
    #expect(storage.saveCredentialCallCount == savesBefore)
    #expect(storage.deleteCredentialCallCount == deletesBefore)
    #expect(manager.servers.first?.label == "Renamed")
    #expect(storage.servers.first?.label == "Renamed", "the label change persists")
  }

  @Test("update server with a replacement credential saves it")
  func updateServerWithReplacementCredentialSaves() {
    let manager = makeManagerWithLoadedService()
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }

    manager.updateServer(id: id, label: "Test", url: "http://test.com", credential: "replacement")

    #expect(storage.credentials[id] == "replacement")
    #expect(storage.saveCredentialLastArgs?.credential == "replacement")
    #expect(storage.saveCredentialLastArgs?.serverID == id)
  }

  @Test("update server without a built service saves the credential and configuration")
  func updateServerWithoutServicePersists() {
    let config = ServerConfig(label: "Loose", url: "http://loose.local", version: .v5)
    let manager = makeManager()
    manager.servers = [config]

    manager.updateServer(id: config.id, label: "Loose Renamed", url: "http://loose.local", credential: "saved")

    #expect(storage.credentials[config.id] == "saved")
    #expect(storage.servers.first?.label == "Loose Renamed")
    #expect(storage.servers.first?.id == config.id)
  }

  @Test("addServer forwards the credential and saves the configuration")
  func addServerForwardsCredentialAndSaves() async throws {
    let manager = makeManager()

    try await manager.addServer(label: "Test", url: "http://test.com", credential: "secret")

    #expect(mockServiceFactory.buildServiceLastCredential == "secret")
    #expect(storage.servers.count == 1)
  }

  @Test("delete server removes the configuration and its credential")
  func deleteServerRemovesConfigurationAndCredential() {
    let manager = makeManager()
    let server = ServerConfig(label: "Test", url: "http://test.com", version: .v6)
    manager.servers = [server]
    storage.credentials[server.id] = "secret"

    manager.deleteServer(id: server.id)

    #expect(storage.servers.isEmpty)
    #expect(storage.credentials[server.id] == nil)
  }

  @Test("verifyCredential builds a bare client with the probe credential")
  func verifyCredentialBuildsBareClient() async throws {
    let manager = makeManagerWithLoadedService()
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let probe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    mockServiceFactory.buildClientStub = probe

    _ = try await manager.verifyCredential(id: id, credential: "fresh-password")

    #expect(mockServiceFactory.buildClientCallCount == 1)
    #expect(mockServiceFactory.buildServiceCallCount == 1, "only loadServers builds the decorated service")
    #expect(mockServiceFactory.buildClientLastCredential == "fresh-password")
    #expect(mockServiceFactory.buildClientLastConfig?.id == id)
    #expect(probe.verifyCredentialCallCount == 1)
    #expect(probe.closeCallCount == 1)
  }

  @Test("failed credential writes keep the live connection and publish no changes", arguments: ["replacement", ""])
  func failedCredentialWriteKeepsLiveConnection(credential: String) async throws {
    let revision = UUID()
    let config = ServerConfig(
      label: "Original", icon: "house", url: "http://test.com", version: .v6, connectionRevision: revision)
    storage.servers = [config]
    storage.credentials[config.id] = "old-password"
    let original = MockPiholeService(id: config.id, label: config.label, url: config.url, version: config.version)
    mockServiceFactory.buildServiceStub = original
    var changes = 0
    let manager = PiholeServerManager(
      connectionStore: storage,
      serviceFactory: mockServiceFactory,
      versionDetector: mockVersionDetector,
      urlSessionFactory: MockURLSessionFactory(),
      persistentChangeHandler: { changes += 1 }
    )
    mockServiceFactory.buildServiceStub = nil
    let failure = PiholeError.unknown("keychain unavailable")
    storage.saveCredentialStub = .failure(failure)
    storage.deleteCredentialStub = .failure(failure)

    let updated = manager.updateServer(
      id: config.id, label: "Renamed", icon: "moon", url: "http://changed.com", credential: credential, version: .v5)
    await settle()

    #expect(!updated)

    #expect(storage.credentials[config.id] == "old-password")
    #expect(storage.saveServersCallCount == 0)
    #expect(storage.servers.first?.label == config.label)
    #expect(storage.servers.first?.icon == config.icon)
    #expect(storage.servers.first?.hasSameConnection(as: config) == true)
    #expect(manager.servers.first?.label == config.label)
    #expect(manager.servers.first?.icon == config.icon)
    #expect(manager.servers.first?.hasSameConnection(as: config) == true)
    #expect(mockServiceFactory.buildServiceCallCount == 1)
    #expect(original.closeCallCount == 0)
    #expect(changes == 0)
    _ = await manager.checkServer(id: config.id)
    #expect(original.checkStatusCallCount == 1)
  }

  @Test("failed credential writes also reject edits without a live service", arguments: ["replacement", ""])
  func failedCredentialWriteWithoutLiveService(credential: String) {
    let config = ServerConfig(label: "Original", url: "http://test.com", version: .v6, connectionRevision: UUID())
    storage.credentials[config.id] = "old-password"
    var changes = 0
    let manager = PiholeServerManager(
      connectionStore: storage,
      serviceFactory: mockServiceFactory,
      versionDetector: mockVersionDetector,
      urlSessionFactory: MockURLSessionFactory(),
      persistentChangeHandler: { changes += 1 }
    )
    manager.servers = [config]
    storage.servers = [config]
    let failure = PiholeError.unknown("keychain unavailable")
    storage.saveCredentialStub = .failure(failure)
    storage.deleteCredentialStub = .failure(failure)

    let updated = manager.updateServer(
      id: config.id, label: "Renamed", url: "http://changed.com", credential: credential)

    #expect(!updated)
    #expect(storage.credentials[config.id] == "old-password")
    #expect(storage.saveServersCallCount == 0)
    #expect(storage.servers.first?.label == config.label)
    #expect(manager.servers.first?.label == config.label)
    #expect(manager.servers.first?.hasSameConnection(as: config) == true)
    #expect(mockServiceFactory.buildServiceCallCount == 0)
    #expect(changes == 0)
  }

  @Test("delete keeps the connection when credential cleanup fails")
  func deleteCredentialFailureKeepsConnectionForRetry() {
    let manager = makeManagerWithLoadedService()
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }
    storage.deleteCredentialStub = .failure(PiholeError.unknown("keychain unavailable"))

    #expect(manager.deleteServer(id: id) == false)

    #expect(storage.deleteCredentialCallCount > 0)
    #expect(manager.servers.map(\.id) == [id])
    #expect(storage.servers.map(\.id) == [id], "the UUID stays saved for cleanup retry")
    #expect(
      storage.credentials[id] == "old-password",
      "a failed credential delete keeps the stored credential")
  }

  @Test("verifyCredential succeeds and closes the probe service")
  func verifyCredentialSucceeds() async throws {
    let manager = makeManagerWithLoadedService()
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let probe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    mockServiceFactory.buildClientStub = probe

    let result = try await manager.verifyCredential(id: id, credential: "fresh-password")
    #expect(result == false, "a real credential on a protected server reports password-protected")
    #expect(probe.verifyCredentialCallCount == 1)
    #expect(probe.checkStatusCallCount == 0)
    #expect(probe.closeCallCount == 1)
  }

  @Test("verifyCredential succeeds with an empty credential (password-less)")
  func verifyCredentialWithEmptyCredential() async throws {
    let manager = makeManagerWithLoadedService()
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let probe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    probe.isPasswordless = true
    mockServiceFactory.buildClientStub = probe

    let result = try await manager.verifyCredential(id: id, credential: "")
    #expect(result == true, "a password-less server must report password-less")
    #expect(probe.verifyCredentialCallCount == 1)
    #expect(probe.checkStatusCallCount == 0)
    #expect(probe.closeCallCount == 1)
  }

  @Test("verifyCredential throws on invalid credentials")
  func verifyCredentialThrowsOnInvalid() async {
    let manager = makeManagerWithLoadedService()
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }
    let probe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    probe.verifyCredentialStub = .failure(PiholeError.invalidCredentials)
    mockServiceFactory.buildClientStub = probe

    await #expect(throws: PiholeError.self) {
      try await manager.verifyCredential(id: id, credential: "wrong")
    }
  }

  @Test("verifyCredential closes the probe even when the probe fails mid-way")
  func verifyCredentialClosesOnProbeFailure() async {
    let manager = makeManagerWithLoadedService()
    guard let id = manager.servers.first?.id else {
      Issue.record("No server")
      return
    }
    // A failed credential probe must still close the probe.
    let probe = MockPiholeAPI(id: id, url: "http://test.com", version: .v6)
    probe.verifyCredentialStub = .failure(PiholeError.network("blip"))
    mockServiceFactory.buildClientStub = probe

    await #expect(throws: PiholeError.self) {
      try await manager.verifyCredential(id: id, credential: "fresh-password")
    }
    #expect(probe.closeCallCount == 1, "probe must not leak a session")
  }

  @Test("updateGravity asks all servers and skips the unsupported ones")
  func updateGravitySkipsUnsupported() async throws {
    let manager = makeManager()
    let v5Service = MockPiholeService(version: .v5)
    let v6Service = MockPiholeService(version: .v6)
    mockServiceFactory.buildServiceHandler = { config in
      config.version == .v5 ? v5Service : v6Service
    }

    mockVersionDetector.detectStub = .success(.v5)
    try await manager.addServer(label: "Old", url: "http://v5.local", credential: "a")
    mockVersionDetector.detectStub = .success(.v6)
    try await manager.addServer(label: "New", url: "http://v6.local", credential: "b")

    let v6ID = try #require(manager.servers.first { $0.version == .v6 }?.id)
    v5Service.updateGravityStub = .failure(
      PiholeError.unsupported("Gravity updates via API are not supported by Pi-hole v5")
    )
    v6Service.updateGravityStub = .success(())

    let results = await manager.updateGravity()

    #expect(results.count == 1)
    guard case .success = results[v6ID] else {
      Issue.record("expected success, got \(String(describing: results[v6ID]))")
      return
    }
    #expect(v5Service.updateGravityCallCount == 1, "v5 must be asked before being skipped")
    #expect(v6Service.updateGravityCallCount == 1)
  }

  @Test("updateGravity aggregates failures")
  func updateGravityAggregatesFailures() async throws {
    let manager = makeManager()
    let service = MockPiholeService()
    mockServiceFactory.buildServiceStub = service

    try await manager.addServer(label: "New", url: "http://v6.local", credential: "b")
    let v6ID = try #require(manager.servers.first?.id)
    service.updateGravityStub = .failure(PiholeError.network("down"))

    let results = await manager.updateGravity()

    guard case .failure(let error) = results[v6ID] else {
      Issue.record("expected failure, got \(String(describing: results[v6ID]))")
      return
    }
    #expect(error == .network("down"))
    #expect(service.updateGravityCallCount == 1)
  }

  // MARK: - Display Labels

  @Test("Uses the requested server's saved label", arguments: ["Kitchen", " Kitchen ", "https://Kitchen"])
  func savedLabel(label: String) {
    let manager = makeManager()
    let server = ServerConfig(label: label, url: "http://192.168.1.20", version: .v6)
    manager.servers = [ServerConfig(label: "Other", url: "http://other.local", version: .v5), server]

    #expect(manager.displayLabel(for: server.id) == label)
  }

  @Test("Uses the hostname when the label is missing or blank", arguments: [nil, "", " \t\n"] as [String?])
  func missingLabel(label: String?) {
    let manager = makeManager()
    let server = ServerConfig(label: label, url: "http://192.168.1.20", version: .v6)
    manager.servers = [server]

    #expect(manager.displayLabel(for: server.id) == "192.168.1.20")
  }

  @Test(
    "URL display names use only the hostname",
    arguments: [
      ("http://192.168.1.20", "192.168.1.20"),
      ("https://pi.hole:8443/admin/", "pi.hole"),
      ("HTTP://pi.hole", "pi.hole"),
      ("HTTPS://pi.hole", "pi.hole"),
      ("pi.hole:8080", "pi.hole:8080"),
      ("http://[::1]:8080/admin/", "[::1]"),
      ("https://pi.hole/a%20b?next=http://other#part", "pi.hole"),
      ("http://[invalid", "http://[invalid"),
      ("http:///admin/", "http:///admin/")
    ]
  )
  func urlDisplayName(url: String, expected: String) {
    let manager = makeManager()
    let server = ServerConfig(url: url, version: .v6)
    manager.servers = [server]

    #expect(manager.displayLabel(for: server.id) == expected)
    #expect(manager.servers[0].url == url)
  }

  @Test("Returns nil for an unknown server")
  func unknownServer() {
    let manager = makeManager()
    manager.servers = [ServerConfig(label: "Kitchen", url: "http://192.168.1.20", version: .v6)]

    #expect(manager.displayLabel(for: UUID()) == nil)
  }

  // MARK: - On-demand reads

  @Test("Manager construction and reload do not send requests; requested reads still work")
  func noWarmup() async throws {
    let service = MockPiholeService()
    storage.servers = [ServerConfig(id: service.id, url: service.url, version: service.version)]
    let factory = MockPiholeServiceFactory()
    factory.buildServiceStub = service
    let manager = PiholeServerManager(
      connectionStore: storage,
      serviceFactory: factory,
      versionDetector: MockPiholeVersionDetector(),
      urlSessionFactory: MockURLSessionFactory()
    )
    manager.reloadServers()
    await settle()
    #expect(service.checkStatusCallCount == 0)
    let status = await manager.getBlockingStatus(scope: .server(service.id))
    #expect(try status[service.id]?.get() == .enabled)
    #expect(service.checkStatusCallCount == 1)
    await manager.closeAll()
    #expect(service.closeCallCount == 1)
  }

}

@MainActor
@Suite("PiholeServerManager - Server Operations")
struct PiholeServerManagerOperationsTests {
  private let mockService1 = MockPiholeService(
    id: UUID(), label: "Server A", url: "http://a.local", version: .v6)
  private let mockService2 = MockPiholeService(
    id: UUID(), label: "Server B", url: "http://b.local", version: .v6)
  private let mockServiceFactory = MockPiholeServiceFactory()
  private let storage = MockConnectionStore()

  private func makeManager() -> PiholeServerManager {
    PiholeServerManager(
      connectionStore: storage,
      serviceFactory: mockServiceFactory,
      versionDetector: MockPiholeVersionDetector(),
      urlSessionFactory: MockURLSessionFactory()
    )
  }

  /// Creates a manager backed by both mock services.
  private func makeManagerWithTwoServers() -> PiholeServerManager {
    storage.servers = [
      ServerConfig(id: mockService1.id, label: "Server A", url: "http://a.local", version: .v6),
      ServerConfig(id: mockService2.id, label: "Server B", url: "http://b.local", version: .v6)
    ]
    mockServiceFactory.buildServiceHandler = { config in
      config.id == mockService1.id ? mockService1 : mockService2
    }
    return makeManager()
  }

  @Test("getRecentBlocked deduplicates by domain")
  func getRecentBlockedDeduplicates() async throws {
    let date = Date()
    mockService1.getRecentBlockedStub = .success([
      BlockedDomain(domain: "ads.com", timestamp: date, fromClientIp: "1.1.1.1"),
      BlockedDomain(domain: "tracker.net", timestamp: date.addingTimeInterval(-10), fromClientIp: "1.1.1.1")
    ])
    mockService2.getRecentBlockedStub = .success([
      BlockedDomain(domain: "ads.com", timestamp: date.addingTimeInterval(-5), fromClientIp: "2.2.2.2"),
      BlockedDomain(domain: "malware.net", timestamp: date, fromClientIp: "2.2.2.2")
    ])

    let manager = makeManagerWithTwoServers()
    let interval = DateInterval(start: date.addingTimeInterval(-3600), end: date)
    let deduped = try await manager.getRecentBlocked(forClientIp: nil, interval: interval)

    #expect(deduped.count == 3)
    #expect(deduped.contains { $0.domain == "ads.com" })
    #expect(deduped.contains { $0.domain == "tracker.net" })
    #expect(deduped.contains { $0.domain == "malware.net" })
    let ads = try #require(deduped.first { $0.domain == "ads.com" })
    #expect(ads.count == 2)
    #expect(ads.timestamp == date)
    #expect(ads.fromClientIp == "1.1.1.1")
  }

  @Test("unblock normalizes domains before the managed call", arguments: ["www.example.com", "example.com"])
  func unblockDomainNormalization(domain: String) async throws {
    let manager = makeManagerWithTwoServers()
    _ = try await manager.unblock(domain: domain, duration: 60)
    #expect(mockService1.unblockDomainLastDomain == "example.com")
    #expect(mockService2.unblockDomainLastDomain == "example.com")
    #expect(mockService1.unblockDomainLastDuration == 60)
    #expect(mockService1.unblockDomainCallCount == 1)
    #expect(mockService2.unblockDomainCallCount == 1)
  }

  @Test("Multi-server workflows preserve additions and no-ops", arguments: [true, false])
  func mixedDomainOutcomes(permanent: Bool) async throws {
    mockService2.unblockDomainStub = .success(.alreadyPresent(enabled: false))
    let manager = makeManagerWithTwoServers()
    let outcomes: [UUID: DomainUnblockOutcome]
    if permanent {
      outcomes = await manager.addToAllowlist(domain: "www.example.com")
    } else {
      outcomes = try await manager.unblock(domain: "www.example.com", duration: 60)
    }
    #expect(outcomes[mockService1.id] == .added)
    #expect(outcomes[mockService2.id] == .alreadyPresent(enabled: false))
    #expect(mockService1.unblockDomainLastDomain == "example.com")
    #expect(mockService2.unblockDomainLastDomain == "example.com")
    #expect(mockService1.unblockDomainLastDuration == (permanent ? nil : 60))
    #expect(mockService1.unblockDomainCallCount == 1)
    #expect(mockService2.unblockDomainCallCount == 1)
    #expect(mockService1.addDomainCallCount == 0)
  }

  @Test("A run of only no-ops returns no additions")
  func allExistingEntries() async throws {
    for service in [mockService1, mockService2] {
      service.unblockDomainStub = .success(.alreadyPresent(enabled: nil))
    }
    let outcomes = try await makeManagerWithTwoServers().unblock(domain: "example.com", duration: 60)
    #expect(outcomes.count == 2)
    #expect(outcomes.values.allSatisfy { $0 == .alreadyPresent(enabled: nil) })
  }

  @Test("Managed failures preserve other server outcomes without manager retries", arguments: [true, false])
  func partialManagedFailure(permanent: Bool) async throws {
    mockService1.unblockDomainStub = .success(permanent ? .promoted : .renewed)
    mockService2.unblockDomainStub = .failure(PiholeError.network("offline"))
    let manager = makeManagerWithTwoServers()
    let outcomes: [UUID: DomainUnblockOutcome]
    if permanent {
      outcomes = await manager.addToAllowlist(domain: "example.com")
    } else {
      outcomes = try await manager.unblock(domain: "example.com", duration: 60)
    }
    #expect(outcomes.count == 1)
    #expect(outcomes[mockService1.id] == (permanent ? .promoted : .renewed))
    #expect(mockService1.unblockDomainCallCount == 1)
    #expect(mockService2.unblockDomainCallCount == 1)
  }
  @Test("Selected reads never contact the other server")
  func selectedServer() async throws {
    mockService1.getQuerySummaryStub = .success(QuerySummary(totalQueries: 100, totalBlocked: 20))
    let manager = makeManagerWithTwoServers()
    let statuses = await manager.getBlockingStatus(scope: .server(mockService1.id))
    let summaries = await manager.getQuerySummary(scope: .server(mockService1.id))

    #expect(Set(statuses.keys) == [mockService1.id])
    #expect(try statuses[mockService1.id]?.get() == .enabled)
    #expect(try summaries[mockService1.id]?.get().totalQueries == 100)
    #expect(try summaries[mockService1.id]?.get().totalBlocked == 20)
    #expect(mockService2.checkStatusCallCount == 0)
    #expect(mockService2.getQuerySummaryCallCount == 0)
  }

  @Test("Missing selected UUID fails each operation without falling back")
  func missingServer() async {
    let manager = makeManagerWithTwoServers()
    let missing = UUID()
    let statuses = await manager.getBlockingStatus(scope: .server(missing))
    let summaries = await manager.getQuerySummary(scope: .server(missing))

    #expect(statuses[missing] == .failure(.unknown("Server not found")))
    if case .failure(.unknown("Server not found")) = summaries[missing] {
    } else {
      Issue.record("Missing summary target must fail")
    }
    #expect(statuses.count == 1)
    #expect(summaries.count == 1)
    #expect(mockService1.checkStatusCallCount + mockService2.checkStatusCallCount == 0)
    #expect(mockService1.getQuerySummaryCallCount + mockService2.getQuerySummaryCallCount == 0)
  }

  @Test("All-server reads retain independent results and exact errors")
  func mixedResults() async throws {
    mockService2.checkStatusStub = .failure(PiholeError.tlsUntrusted)
    mockService2.getQuerySummaryStub = .failure(PiholeError.decoding("bad summary"))
    let manager: any PiholeServerManaging = makeManagerWithTwoServers()

    let statuses = await manager.getBlockingStatus(scope: .all)
    let summaries = await manager.getQuerySummary(scope: .all)

    #expect(try statuses[mockService1.id]?.get() == .enabled)
    #expect(statuses[mockService2.id] == .failure(.tlsUntrusted))
    #expect(try summaries[mockService1.id]?.get().totalQueries == 0)
    if case .failure(.decoding("bad summary")) = summaries[mockService2.id] {
    } else {
      Issue.record("Summary error was lost")
    }
  }

  @Test("Empty all-server requests return no results")
  func emptyServers() async {
    let manager = PiholeServerManager(
      connectionStore: storage,
      serviceFactory: MockPiholeServiceFactory(),
      versionDetector: MockPiholeVersionDetector(),
      urlSessionFactory: MockURLSessionFactory()
    )
    #expect(await manager.getBlockingStatus(scope: .all).isEmpty)
    #expect(await manager.getQuerySummary(scope: .all).isEmpty)
  }

  @Test("A no-target scope contacts no configured service")
  func noTargetScope() async {
    let manager = makeManagerWithTwoServers()

    let statuses = await manager.getBlockingStatus(scope: .noTarget)
    let summaries = await manager.getQuerySummary(scope: .noTarget)

    #expect(statuses.isEmpty)
    #expect(summaries.isEmpty)
    #expect(mockService1.checkStatusCallCount + mockService2.checkStatusCallCount == 0)
    #expect(mockService1.getQuerySummaryCallCount + mockService2.getQuerySummaryCallCount == 0)
  }

  @Test("Real and mock readers honor the same scope contract", arguments: [false, true])
  func scopedReaderContract(queuedSummaries: Bool) async throws {
    mockService1.getQuerySummaryStub = .success(QuerySummary(totalQueries: 100, totalBlocked: 20))
    mockService2.checkStatusStub = .failure(PiholeError.tlsUntrusted)
    mockService2.getQuerySummaryStub = .failure(PiholeError.decoding("bad summary"))
    let real = makeManagerWithTwoServers()
    let mock = MockPiholeServerManager()
    mock.servers = real.servers
    mock.getBlockingStatusStub = [mockService1.id: .success(.enabled), mockService2.id: .failure(.tlsUntrusted)]
    let summaries: [UUID: Result<QuerySummary, PiholeError>] = [
      mockService1.id: .success(QuerySummary(totalQueries: 100, totalBlocked: 20)),
      mockService2.id: .failure(.decoding("bad summary"))
    ]
    if queuedSummaries {
      mock.getQuerySummaryResponses = [summaries, summaries, summaries, summaries, summaries]
    } else {
      mock.getQuerySummaryStub = summaries
    }
    let missing = UUID()
    for reader: any PiholeServerManaging in [real, mock] {
      let selectedStatus = await reader.getBlockingStatus(scope: .server(mockService1.id))
      let selectedSummary = await reader.getQuerySummary(scope: .server(mockService1.id))
      #expect(Set(selectedStatus.keys) == [mockService1.id])
      #expect(Set(selectedSummary.keys) == [mockService1.id])
      #expect(try selectedStatus[mockService1.id]?.get() == .enabled)
      #expect(try selectedSummary[mockService1.id]?.get().totalQueries == 100)

      let unknownStatus = await reader.getBlockingStatus(scope: .server(missing))
      let unknownSummary = await reader.getQuerySummary(scope: .server(missing))
      #expect(Set(unknownStatus.keys) == [missing])
      #expect(Set(unknownSummary.keys) == [missing])
      #expect(unknownStatus[missing] == .failure(.unknown("Server not found")))
      if case .failure(.unknown("Server not found")) = unknownSummary[missing] {
      } else {
        Issue.record("Unknown summary target must fail")
      }

      let noTargetStatus = await reader.getBlockingStatus(scope: .noTarget)
      let noTargetSummary = await reader.getQuerySummary(scope: .noTarget)
      #expect(noTargetStatus.isEmpty)
      #expect(noTargetSummary.isEmpty)

      let allStatus = await reader.getBlockingStatus(scope: .all)
      let allSummary = await reader.getQuerySummary(scope: .all)
      #expect(Set(allStatus.keys) == [mockService1.id, mockService2.id])
      #expect(Set(allSummary.keys) == [mockService1.id, mockService2.id])
      #expect(allStatus[mockService2.id] == .failure(.tlsUntrusted))
      if case .failure(.decoding("bad summary")) = allSummary[mockService2.id] {
      } else {
        Issue.record("Summary failure must be preserved")
      }
    }

    // Keep the old responses to expose stale stub entries after configuration changes.
    real.deleteServer(id: mockService2.id)
    mock.servers = real.servers
    for reader: any PiholeServerManaging in [real, mock] {
      let status = await reader.getBlockingStatus(scope: .all)
      let summary = await reader.getQuerySummary(scope: .all)
      #expect(Set(status.keys) == [mockService1.id])
      #expect(Set(summary.keys) == [mockService1.id])
    }

    real.deleteServer(id: mockService1.id)
    mock.servers = []
    for reader: any PiholeServerManaging in [real, mock] {
      #expect(await reader.getBlockingStatus(scope: .all).isEmpty)
      #expect(await reader.getQuerySummary(scope: .all).isEmpty)
    }
  }

}

@MainActor
@Suite("PiholeServerManager storage integration")
struct PiholeServerManagerStorageTests {
  private let keychain = MockKeychainManager()
  private let factory = MockPiholeServiceFactory()
  private let detector = MockPiholeVersionDetector()
  private let sharedData = TestDefaults.makeNamedSuite()
  private var sharedDataSuite: UserDefaults { sharedData.suite }

  private func makeStorage() -> ConcreteConnectionStore {
    ConcreteConnectionStore(
      serversSuite: sharedDataSuite,
      keychain: keychain
    )
  }

  private func makeManager(_ storage: any ConnectionStoring) -> PiholeServerManager {
    PiholeServerManager(
      connectionStore: storage,
      serviceFactory: factory,
      versionDetector: detector,
      urlSessionFactory: MockURLSessionFactory()
    )
  }

  /// Preserves labels during sync, matching the real factory.
  private func forwardConfigFields() {
    factory.buildServiceHandler = { config in
      MockPiholeService(id: config.id, label: config.label, url: config.url, version: config.version)
    }
  }

  @Test("reload rereads externally replaced configurations")
  func reloadRereadsExternalChanges() throws {
    forwardConfigFields()
    let first = ServerConfig(label: "First", icon: "star", url: "http://first.local", version: .v5)
    Defaults[.servers(suite: sharedDataSuite)] = [first]
    try keychain.saveCredential("first-secret", for: first.id)
    let storage = makeStorage()

    let manager = makeManager(storage)

    #expect(manager.servers.map(\.id) == [first.id])
    #expect(manager.servers.first?.icon == "star")
    let forwarded = try #require(factory.buildServiceLastConfig)
    #expect(forwarded.id == first.id)
    #expect(forwarded.label == "First")
    #expect(forwarded.icon == "star")
    #expect(forwarded.url == "http://first.local")
    #expect(forwarded.version == .v5)
    #expect(factory.buildServiceLastCredential == "first-secret")

    // Another process replaces the stored configuration while the app runs.
    let second = ServerConfig(
      label: "Second", icon: "bolt", url: "http://second.local:8443", version: .v6)
    Defaults[.servers(suite: sharedDataSuite)] = [second]
    try keychain.saveCredential("second-secret", for: second.id)

    manager.reloadServers()

    #expect(manager.servers.map(\.id) == [second.id], "reload replaces the in-memory list")
    #expect(manager.servers.first?.icon == "bolt")
    #expect(manager.servers.first?.url == "http://second.local:8443")
    #expect(manager.servers.first?.version == .v6)
    let reloadedForwarded = try #require(factory.buildServiceLastConfig)
    #expect(reloadedForwarded.id == second.id)
    #expect(reloadedForwarded.label == "Second")
    #expect(reloadedForwarded.icon == "bolt")
    #expect(reloadedForwarded.url == "http://second.local:8443")
    #expect(reloadedForwarded.version == .v6)
    #expect(factory.buildServiceLastCredential == "second-secret")
  }

  @Test("update and save preserve icons and order across reloads")
  func updatePreservesIconAndOrder() throws {
    forwardConfigFields()
    let first = ServerConfig(label: "A", icon: "star", url: "http://a.local", version: .v6)
    let second = ServerConfig(label: "B", icon: "bolt", url: "http://b.local", version: .v6)
    Defaults[.servers(suite: sharedDataSuite)] = [first, second]
    try keychain.saveCredential("a-secret", for: first.id)
    try keychain.saveCredential("b-secret", for: second.id)
    let storage = makeStorage()
    let manager = makeManager(storage)
    let buildsBefore = factory.buildServiceCallCount

    manager.updateServer(
      id: second.id, label: "B2", icon: "moon", url: "http://b2.local", credential: nil)

    #expect(factory.buildServiceCallCount == buildsBefore, "an edit must not rebuild the decorator")
    #expect(factory.buildClientCallCount == 1, "a URL change builds a replacement client")
    #expect(factory.buildClientLastCredential == "b-secret", "nil means no credential change")

    #expect(manager.servers.map(\.id) == [first.id, second.id], "update keeps the stored order")
    #expect(manager.servers.first?.icon == "star", "the untouched server keeps its icon")
    #expect(manager.servers.last?.label == "B2")
    #expect(manager.servers.last?.icon == "moon")
    #expect(manager.servers.last?.url == "http://b2.local")

    let persisted = storage.loadServers()
    #expect(persisted.map(\.id) == [first.id, second.id])
    #expect(persisted.first?.icon == "star")
    #expect(persisted.last?.label == "B2")
    #expect(persisted.last?.icon == "moon")
    #expect(persisted.last?.url == "http://b2.local")

    // A relaunch over the same backing stores sees the saved order and fields.
    let relaunched = makeManager(makeStorage())
    #expect(relaunched.servers.map(\.id) == [first.id, second.id])
    #expect(relaunched.servers.first?.icon == "star")
    #expect(relaunched.servers.last?.label == "B2")
    #expect(relaunched.servers.last?.icon == "moon")
    #expect(relaunched.servers.last?.url == "http://b2.local")
  }
}
