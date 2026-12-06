import Foundation
import Testing

@Suite("Integration support")
@MainActor
struct IntegrationSupportTests {
  @Test(
    "Malformed endpoint overrides fail instead of selecting another service",
    arguments: ["", "http://[", "localhost:18086", "/relative", "file:///tmp/pihole", "http:///api"]
  )
  func rejectsMalformedOverride(raw: String) async {
    #expect(throws: IntegrationEnvironmentError.invalidURLOverride(key: "HOLEBERRY_V6_URL", value: raw)) {
      try IntegrationEnvironment.baseURL(for: .v6, environment: ["HOLEBERRY_V6_URL": raw])
    }
  }

  @Test("Each lane uses its own endpoint override", arguments: IntegrationTarget.allCases)
  func endpointOverride(target: IntegrationTarget) throws {
    let url = try IntegrationEnvironment.baseURL(
      for: target,
      environment: [
        "HOLEBERRY_V5_URL": "http://localhost:19085",
        "HOLEBERRY_V5_LEGACY_URL": "http://localhost:19088",
        "HOLEBERRY_V6_URL": "https://localhost:19086/api",
        "HOLEBERRY_V6_OPEN_URL": "http://localhost:19087"
      ]
    )
    switch target {
    case .v5:
      #expect(url.absoluteString == "http://localhost:19085")
    case .v5Legacy:
      #expect(url.absoluteString == "http://localhost:19088")
    case .v6:
      #expect(url.absoluteString == "https://localhost:19086/api")
    case .v6Open:
      #expect(url.absoluteString == "http://localhost:19087")
    }
  }

  @Test("Absent endpoint overrides use the local containers", arguments: IntegrationTarget.allCases)
  func defaultEndpoint(target: IntegrationTarget) throws {
    let url = try IntegrationEnvironment.baseURL(for: target, environment: [:])
    switch target {
    case .v5:
      #expect(url.absoluteString == "http://127.0.0.1:18085")
    case .v5Legacy:
      #expect(url.absoluteString == "http://127.0.0.1:18088")
    case .v6:
      #expect(url.absoluteString == "http://127.0.0.1:18086")
    case .v6Open:
      #expect(url.absoluteString == "http://127.0.0.1:18087")
    }
  }

  @Test("The v6 HTTPS endpoint uses its own override")
  func v6HTTPSOverride() throws {
    #expect(
      try IntegrationEnvironment.v6HTTPSURL(environment: [:])
        == URL(string: "https://127.0.0.1:18444"))
    #expect(
      try IntegrationEnvironment.v6HTTPSURL(
        environment: ["HOLEBERRY_V6_HTTPS_URL": "https://localhost:19443"])
        == URL(string: "https://localhost:19443"))
  }

  @Test(
    "The v6 HTTPS override rejects malformed and non-HTTPS URLs",
    arguments: [
      "", "http://127.0.0.1:18444", "http://localhost:19443", "http://[", "localhost:19443",
      "/relative", "file:///tmp/pihole", "http:///api"
    ]
  )
  func v6HTTPSRejectsMalformedOrNonHTTPSOverride(raw: String) {
    #expect(
      throws: IntegrationEnvironmentError.invalidHTTPSURLOverride(
        key: "HOLEBERRY_V6_HTTPS_URL",
        value: raw)
    ) {
      try IntegrationEnvironment.v6HTTPSURL(
        environment: ["HOLEBERRY_V6_HTTPS_URL": raw])
    }
  }

  @Test("A missing certificate fixture reports its path")
  func missingCertificateFixtureFails() {
    let url = IntegrationEnvironment.tlsDirectory.appendingPathComponent("does-not-exist.pem")
    #expect(throws: IntegrationEnvironmentError.certificateFileUnavailable(path: url.path)) {
      try IntegrationEnvironment.certificateFingerprint(at: url)
    }
  }

  @Test("A PEM without a certificate block is rejected")
  func malformedCertificateFixtureFails() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("\(UUID().uuidString).pem")
    try "not a certificate".write(to: url, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: url) }

    #expect(throws: IntegrationEnvironmentError.certificateFileMalformed(path: url.path)) {
      try IntegrationEnvironment.certificateFingerprint(at: url)
    }
  }

  @Test("Absent, empty and all selections cover every lane", arguments: [nil, "", "   ", "all"])
  func parseSelectionDefaults(raw: String?) throws {
    #expect(try IntegrationEnvironment.parseSelection(raw) == IntegrationTarget.allCases)
  }

  @Test("A single lane parses to one target")
  func parseSelectionSingleLane() throws {
    #expect(try IntegrationEnvironment.parseSelection("v5") == [.v5])
    #expect(try IntegrationEnvironment.parseSelection("v5-legacy") == [.v5Legacy])
  }

  @Test("A lane subset keeps declaration order and trims whitespace")
  func parseSelectionSubset() throws {
    #expect(try IntegrationEnvironment.parseSelection("v5,v6-open") == [.v5, .v6Open])
    #expect(try IntegrationEnvironment.parseSelection(" v5 , v6 ") == [.v5, .v6])
    #expect(try IntegrationEnvironment.parseSelection("v6-open, v5") == [.v5, .v6Open])
    #expect(try IntegrationEnvironment.parseSelection("v5-legacy, v5") == [.v5, .v5Legacy])
    #expect(try IntegrationEnvironment.parseSelection("v5,") == [.v5])
  }

  @Test("A delimiter-only selection is rejected", arguments: [",", ",,,", " , "])
  func parseSelectionRejectsDelimiterOnly(raw: String) {
    let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(
      throws: IntegrationLaneError.unknownLane(name: name, valid: ["v5", "v5-legacy", "v6", "v6-open"])
    ) {
      try IntegrationEnvironment.parseSelection(raw)
    }
  }

  @Test("Duplicate lanes collapse to one target")
  func parseSelectionCollapsesDuplicates() throws {
    #expect(try IntegrationEnvironment.parseSelection("v5,v5") == [.v5])
  }

  @Test("An unknown lane names the value and the valid lanes")
  func parseSelectionRejectsUnknownLane() {
    do {
      _ = try IntegrationEnvironment.parseSelection("v7")
      Issue.record("v7 must not parse as a lane")
    } catch {
      #expect(
        error as? IntegrationLaneError
          == .unknownLane(name: "v7", valid: ["v5", "v5-legacy", "v6", "v6-open"])
      )
      let description = error.localizedDescription
      #expect(description.contains("v7"))
      #expect(description.contains("v5, v5-legacy, v6, v6-open"))
    }
  }

  @Test("An unknown lane selects no targets for discovery")
  func selectedRejectsUnknownLane() {
    #expect(
      IntegrationEnvironment.selected(environment: [IntegrationEnvironment.targetsKey: "v7"]).isEmpty
    )
    #expect(
      IntegrationEnvironment.selected(environment: [IntegrationEnvironment.targetsKey: ""])
        == IntegrationTarget.allCases
    )
  }

  @Test("Validation rejects an unknown lane")
  func validateSelectionRejectsUnknownLane() {
    #expect(
      throws: IntegrationLaneError.unknownLane(
        name: "v7", valid: ["v5", "v5-legacy", "v6", "v6-open"])
    ) {
      try IntegrationEnvironment.validateSelection(
        environment: [IntegrationEnvironment.targetsKey: "v7"]
      )
    }
  }

  @Test("Validation accepts a lane subset")
  func validateSelectionAcceptsSubset() throws {
    try IntegrationEnvironment.validateSelection(
      environment: [IntegrationEnvironment.targetsKey: "v5,v5-legacy,v6-open"]
    )
  }

  @Test("The process environment names valid lanes")
  func processEnvironmentIsValid() throws {
    try IntegrationEnvironment.validateSelection()
  }

  @Test("Polling observes a condition that becomes true at the deadline")
  func observesDeadline() async throws {
    let clock = ContinuousClock()
    let readyAt = clock.now.advanced(by: .milliseconds(20))
    try await pollUntil(timeout: .milliseconds(20), interval: .seconds(1), description: "deadline") {
      clock.now >= readyAt
    }
  }

  @Test("Polling times out when the condition stays false")
  func timesOut() async {
    await #expect(throws: PollingError.timedOut("never ready")) {
      try await pollUntil(timeout: .milliseconds(10), description: "never ready") { false }
    }
  }
}
