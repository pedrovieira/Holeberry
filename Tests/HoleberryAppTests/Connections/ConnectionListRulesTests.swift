import Foundation
import HoleberryCore
import Testing

@Suite("Connection list rules")
struct ConnectionListViewTests {
  private let servers = [
    ServerConfig(label: "Home", url: "http://10.0.0.5", version: .v6)
  ]

  @Test("row 66: a saved server hides its discovered instance")
  func unconfiguredInstancesHidesSavedHost() {
    let instances = ConnectionListView.unconfiguredInstances(
      ["10.0.0.5", "10.0.0.6"],
      address: { $0 },
      servers: servers
    )
    #expect(instances == ["10.0.0.6"])
  }

  @Test("row 67: the port and path do not affect the match")
  func unconfiguredInstancesIgnoresPortAndPath() {
    let servers = [ServerConfig(label: "Home", url: "http://10.0.0.5:8080/pihole", version: .v6)]
    let instances = ConnectionListView.unconfiguredInstances(
      ["10.0.0.5", "10.0.0.6"],
      address: { $0 },
      servers: servers
    )
    #expect(instances == ["10.0.0.6"])
  }

  @Test("row 68: the host match is exact and case-sensitive")
  func unconfiguredInstancesIsCaseSensitive() {
    let upper = [ServerConfig(label: "Home", url: "http://PI.HOLE", version: .v6)]
    #expect(
      ConnectionListView.unconfiguredInstances(["pi.hole"], address: { $0 }, servers: upper)
        == ["pi.hole"]
    )

    let other = [ServerConfig(label: "Home", url: "http://192.168.1.20", version: .v6)]
    #expect(
      ConnectionListView.unconfiguredInstances(["192.168.1.2"], address: { $0 }, servers: other)
        == ["192.168.1.2"]
    )
  }

  @Test("row 69: a URL without a host falls back to a substring match")
  func unconfiguredInstancesSubstringFallback() {
    let legacy = [ServerConfig(label: "Home", url: "192.168.1.20", version: .v6)]
    #expect(
      ConnectionListView.unconfiguredInstances(["192.168.1.2"], address: { $0 }, servers: legacy)
        .isEmpty
    )
  }

  @Test("row 70: two servers block adding and scanning")
  func addAndScanLimits() {
    #expect(ConnectionListView.canAddConnection(serverCount: 0))
    #expect(ConnectionListView.canAddConnection(serverCount: 1))
    #expect(!ConnectionListView.canAddConnection(serverCount: 2))

    #expect(ConnectionListView.shouldScan(serverCount: 0))
    #expect(ConnectionListView.shouldScan(serverCount: 1))
    #expect(!ConnectionListView.shouldScan(serverCount: 2))
  }

  @Test("row 71: the available section, filled slots first")
  func availableSection() {
    #expect(
      ConnectionListView.availableSection(serverCount: 2, isScanning: true, hasInstances: true)
        == .slotsFilled
    )
    #expect(
      ConnectionListView.availableSection(serverCount: 1, isScanning: true, hasInstances: false)
        == .scanning
    )
    #expect(
      ConnectionListView.availableSection(serverCount: 1, isScanning: false, hasInstances: false)
        == .noneFound
    )
    #expect(
      ConnectionListView.availableSection(serverCount: 1, isScanning: false, hasInstances: true)
        == .instances
    )
    #expect(
      ConnectionListView.availableSection(serverCount: 1, isScanning: true, hasInstances: true)
        == .instances
    )
  }

  @Test("row 72: the form prefill uses plain HTTP")
  func prefillURL() {
    #expect(ConnectionListView.prefillURL(for: "192.168.1.2") == "http://192.168.1.2")
  }

  @Test("row 73: the maximum message shows only when full")
  func maxConnectionsMessage() {
    #expect(!ConnectionListView.showsMaxConnectionsMessage(serverCount: 0))
    #expect(!ConnectionListView.showsMaxConnectionsMessage(serverCount: 1))
    #expect(ConnectionListView.showsMaxConnectionsMessage(serverCount: 2))
    #expect(!ConnectionListView.canAddConnection(serverCount: 2))
  }
}
