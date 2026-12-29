import Foundation
import Testing

@testable import HoleberryCore

@Suite("DeviceQueryCount")
struct DeviceQueryCountTests {
  private let home = UUID()
  private let office = UUID()
  private let third = UUID()

  @Test("A device that is missing from the blocked list has 0 blocked")
  func missingFromBlockedList() {
    let result = DeviceQueryCount.joined(
      total: [DeviceTotal(name: "tv", ip: "10.0.0.2", count: 7)],
      blocked: []
    )

    #expect(
      result == [DeviceQueryCount(name: "tv", ip: "10.0.0.2", queries: 7, blocked: 0)]
    )
  }

  @Test("A device in the blocked list only is kept")
  func blockedListOnly() {
    let result = DeviceQueryCount.joined(
      total: [],
      blocked: [DeviceTotal(name: "phone", ip: "10.0.0.3", count: 3)]
    )

    #expect(
      result == [DeviceQueryCount(name: "phone", ip: "10.0.0.3", queries: 3, blocked: 3)]
    )
  }

  @Test("Queries are never lower than blocked")
  func queriesAtLeastBlocked() {
    let result = DeviceQueryCount.joined(
      total: [DeviceTotal(name: "tv", ip: "10.0.0.2", count: 5)],
      blocked: [DeviceTotal(name: "tv", ip: "10.0.0.2", count: 6)]
    )

    #expect(
      result == [DeviceQueryCount(name: "tv", ip: "10.0.0.2", queries: 6, blocked: 6)]
    )
  }

  @Test("A total row without a name takes the blocked row's name")
  func totalRowWithoutNameTakesBlockedName() {
    let result = DeviceQueryCount.joined(
      total: [DeviceTotal(name: nil, ip: "10.0.0.2", count: 7)],
      blocked: [DeviceTotal(name: "tv", ip: "10.0.0.2", count: 2)]
    )

    #expect(
      result == [DeviceQueryCount(name: "tv", ip: "10.0.0.2", queries: 7, blocked: 2)]
    )
  }

  @Test("The total row's name wins over the blocked row's name")
  func totalRowNameWins() {
    let result = DeviceQueryCount.joined(
      total: [DeviceTotal(name: "tv", ip: "10.0.0.2", count: 7)],
      blocked: [DeviceTotal(name: "old-tv", ip: "10.0.0.2", count: 2)]
    )

    #expect(
      result == [DeviceQueryCount(name: "tv", ip: "10.0.0.2", queries: 7, blocked: 2)]
    )
  }

  @Test("An empty name is nil")
  func emptyNameIsNil() {
    let device = DeviceTotal(name: "", ip: "10.0.0.4", count: 1)

    #expect(device.name == nil)
  }

  @Test("Equal names on one IP are added")
  func equalNamesAreAdded() {
    let merged = DeviceQueryCount.merged([
      (
        serverID: home,
        devices: [DeviceQueryCount(name: "LG.lan", ip: "10.0.0.5", queries: 10, blocked: 2)]
      ),
      (
        serverID: office,
        devices: [DeviceQueryCount(name: "lg.lan", ip: "10.0.0.5", queries: 5, blocked: 1)]
      )
    ])

    #expect(
      merged
        == [
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "LG.lan", ip: "10.0.0.5", queries: 15, blocked: 3),
            serverID: nil
          )
        ]
    )
  }

  @Test("A missing name takes the name of the other server")
  func missingNameTakesOtherName() {
    let merged = DeviceQueryCount.merged([
      (
        serverID: home,
        devices: [DeviceQueryCount(name: nil, ip: "10.0.0.5", queries: 10, blocked: 2)]
      ),
      (
        serverID: office,
        devices: [DeviceQueryCount(name: "LG.lan", ip: "10.0.0.5", queries: 5, blocked: 1)]
      )
    ])

    #expect(
      merged
        == [
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "LG.lan", ip: "10.0.0.5", queries: 15, blocked: 3),
            serverID: nil
          )
        ]
    )
  }

  @Test("Different names on one IP stay apart and name their server")
  func differentNamesStayApart() {
    let merged = DeviceQueryCount.merged([
      (
        serverID: home,
        devices: [DeviceQueryCount(name: "Phone", ip: "10.0.0.6", queries: 10, blocked: 2)]
      ),
      (
        serverID: office,
        devices: [DeviceQueryCount(name: "Tablet", ip: "10.0.0.6", queries: 5, blocked: 1)]
      )
    ])

    #expect(
      merged
        == [
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "Phone", ip: "10.0.0.6", queries: 10, blocked: 2),
            serverID: home
          ),
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "Tablet", ip: "10.0.0.6", queries: 5, blocked: 1),
            serverID: office
          )
        ]
    )
  }

  @Test(
    "Server-local rows of two servers stay apart",
    arguments: ["127.0.0.1", "127.0.0.2", "127.0.0.53", "::1", "::"]
  )
  func serverLocalRowsStayApart(ip: String) {
    let merged = DeviceQueryCount.merged([
      (
        serverID: home,
        devices: [DeviceQueryCount(name: "localhost", ip: ip, queries: 10, blocked: 2)]
      ),
      (
        serverID: office,
        devices: [DeviceQueryCount(name: "localhost", ip: ip, queries: 5, blocked: 1)]
      )
    ])

    #expect(
      merged
        == [
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "localhost", ip: ip, queries: 10, blocked: 2),
            serverID: home
          ),
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "localhost", ip: ip, queries: 5, blocked: 1),
            serverID: office
          )
        ]
    )
  }

  @Test("An IP that only looks similar is added across servers")
  func similarIPIsAddedAcrossServers() {
    let merged = DeviceQueryCount.merged([
      (
        serverID: home,
        devices: [DeviceQueryCount(name: "tv", ip: "12.7.0.1", queries: 10, blocked: 2)]
      ),
      (
        serverID: office,
        devices: [DeviceQueryCount(name: "tv", ip: "12.7.0.1", queries: 5, blocked: 1)]
      )
    ])

    #expect(
      merged
        == [
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "tv", ip: "12.7.0.1", queries: 15, blocked: 3),
            serverID: nil
          )
        ]
    )
  }

  @Test("A loopback row of the only server names no server")
  func singleServerLoopbackHasNoServerID() {
    let merged = DeviceQueryCount.merged([
      (
        serverID: home,
        devices: [DeviceQueryCount(name: "localhost", ip: "127.0.0.1", queries: 10, blocked: 2)]
      )
    ])

    #expect(
      merged
        == [
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "localhost", ip: "127.0.0.1", queries: 10, blocked: 2),
            serverID: nil
          )
        ]
    )
  }

  @Test("Rows are sorted by queries, then IP")
  func rowsSortedByQueriesThenIP() {
    let merged = DeviceQueryCount.merged([
      (
        serverID: home,
        devices: [
          DeviceQueryCount(name: "nine", ip: "10.0.0.9", queries: 5, blocked: 0),
          DeviceQueryCount(name: "seven", ip: "10.0.0.7", queries: 8, blocked: 0),
          DeviceQueryCount(name: "two", ip: "10.0.0.2", queries: 5, blocked: 0)
        ]
      )
    ])

    #expect(
      merged
        == [
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "seven", ip: "10.0.0.7", queries: 8, blocked: 0),
            serverID: nil
          ),
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "two", ip: "10.0.0.2", queries: 5, blocked: 0),
            serverID: nil
          ),
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "nine", ip: "10.0.0.9", queries: 5, blocked: 0),
            serverID: nil
          )
        ]
    )
  }

  @Test("A sum that is too large stops at Int.max")
  func sumStopsAtIntMax() {
    let merged = DeviceQueryCount.merged([
      (
        serverID: home,
        devices: [
          DeviceQueryCount(name: "tv", ip: "10.0.0.8", queries: Int.max, blocked: Int.max)
        ]
      ),
      (
        serverID: office,
        devices: [DeviceQueryCount(name: "tv", ip: "10.0.0.8", queries: 1, blocked: 1)]
      )
    ])

    #expect(
      merged
        == [
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "tv", ip: "10.0.0.8", queries: Int.max, blocked: Int.max),
            serverID: nil
          )
        ]
    )
  }

  @Test("No results give no rows")
  func noResultsGiveNoRows() {
    #expect(DeviceQueryCount.merged([]).isEmpty)
  }

  @Test("A nameless row with two or more names stays apart")
  func namelessRowWithDistinctNamesStaysApart() {
    let merged = DeviceQueryCount.merged([
      (
        serverID: home,
        devices: [DeviceQueryCount(name: nil, ip: "10.0.0.6", queries: 5, blocked: 1)]
      ),
      (
        serverID: office,
        devices: [DeviceQueryCount(name: "Phone", ip: "10.0.0.6", queries: 5, blocked: 1)]
      ),
      (
        serverID: third,
        devices: [DeviceQueryCount(name: "Tablet", ip: "10.0.0.6", queries: 5, blocked: 1)]
      )
    ])

    #expect(
      merged
        == [
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: nil, ip: "10.0.0.6", queries: 5, blocked: 1),
            serverID: home
          ),
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "Phone", ip: "10.0.0.6", queries: 5, blocked: 1),
            serverID: office
          ),
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "Tablet", ip: "10.0.0.6", queries: 5, blocked: 1),
            serverID: third
          )
        ]
    )
  }

  @Test("The first name in server order wins")
  func firstNonNilNameWins() {
    let merged = DeviceQueryCount.merged([
      (
        serverID: office,
        devices: [DeviceQueryCount(name: "lg.lan", ip: "10.0.0.5", queries: 10, blocked: 2)]
      ),
      (
        serverID: home,
        devices: [DeviceQueryCount(name: "LG.lan", ip: "10.0.0.5", queries: 5, blocked: 1)]
      )
    ])

    #expect(
      merged
        == [
          MergedDeviceQueryCount(
            device: DeviceQueryCount(name: "lg.lan", ip: "10.0.0.5", queries: 15, blocked: 3),
            serverID: nil
          )
        ]
    )
  }

  @Test("Joined rows are sorted by queries, then IP")
  func joinedRowsAreSorted() {
    let rows = DeviceQueryCount.joined(
      total: [
        DeviceTotal(name: "nine", ip: "10.0.0.9", count: 5),
        DeviceTotal(name: "seven", ip: "10.0.0.7", count: 8),
        DeviceTotal(name: "two", ip: "10.0.0.2", count: 5)
      ],
      blocked: []
    )

    #expect(
      rows
        == [
          DeviceQueryCount(name: "seven", ip: "10.0.0.7", queries: 8, blocked: 0),
          DeviceQueryCount(name: "two", ip: "10.0.0.2", queries: 5, blocked: 0),
          DeviceQueryCount(name: "nine", ip: "10.0.0.9", queries: 5, blocked: 0)
        ]
    )
  }
}
