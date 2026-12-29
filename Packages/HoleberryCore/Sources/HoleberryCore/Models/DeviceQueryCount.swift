import Foundation

/// Query counts for one device on one server.
public struct DeviceQueryCount: Equatable, Sendable {
  /// Pi-hole cuts the total and the blocked list separately. A limit below the
  /// number of devices can give wrong counts.
  public static let fetchLimit = 10_000

  /// `nil` when Pi-hole has no name.
  public let name: String?
  public let ipAddress: String
  /// All queries from the device, blocked queries included.
  public let totalQueries: Int
  public let totalBlocked: Int

  public init(name: String?, ipAddress: String, totalQueries: Int, totalBlocked: Int) {
    self.name = name
    self.ipAddress = ipAddress
    self.totalQueries = totalQueries
    self.totalBlocked = totalBlocked
  }

  /// Joins the two Pi-hole lists of one server by IP. `totalQueries` is never lower than `totalBlocked`.
  static func joined(total: [DeviceTotal], blocked: [DeviceTotal]) -> [DeviceQueryCount] {
    let blockedByIP = Dictionary(blocked.map { ($0.ipAddress, $0) }) { first, _ in first }
    let totalIPs = Set(total.map(\.ipAddress))
    var rows: [DeviceQueryCount] = []

    for item in total {
      let blockedItem = blockedByIP[item.ipAddress]
      let blockedCount = blockedItem?.count ?? 0
      rows.append(
        DeviceQueryCount(
          name: item.name ?? blockedItem?.name,
          ipAddress: item.ipAddress,
          totalQueries: max(item.count, blockedCount),
          totalBlocked: blockedCount
        )
      )
    }

    for item in blocked where !totalIPs.contains(item.ipAddress) {
      rows.append(
        DeviceQueryCount(
          name: item.name,
          ipAddress: item.ipAddress,
          totalQueries: item.count,
          totalBlocked: item.count
        )
      )
    }

    return sorted(rows, by: \.self)
  }

  /// Combines servers, in the given server order.
  public static func merged(
    _ results: [(serverID: UUID, devices: [DeviceQueryCount])]
  ) -> [MergedDeviceQueryCount] {
    let hasMultipleServers = results.count > 1
    var ipOrder: [String] = []
    var rowsByIP: [String: [(serverID: UUID, device: DeviceQueryCount)]] = [:]

    for result in results {
      for device in result.devices {
        if rowsByIP[device.ipAddress] == nil {
          ipOrder.append(device.ipAddress)
        }
        rowsByIP[device.ipAddress, default: []].append((result.serverID, device))
      }
    }

    var mergedRows: [MergedDeviceQueryCount] = []
    for address in ipOrder {
      guard let rows = rowsByIP[address] else { continue }
      if isServerLocal(address) {
        for row in rows {
          mergedRows.append(
            MergedDeviceQueryCount(
              device: row.device,
              serverID: hasMultipleServers ? row.serverID : nil
            )
          )
        }
        continue
      }

      let names = rows.compactMap { $0.device.name }
      let distinctNames = Set(names.map { $0.lowercased() })
      if distinctNames.count <= 1 {
        mergedRows.append(
          MergedDeviceQueryCount(
            device: summedDevice(rows: rows, address: address, name: names.first),
            serverID: nil
          )
        )
      } else {
        for row in rows {
          mergedRows.append(MergedDeviceQueryCount(device: row.device, serverID: row.serverID))
        }
      }
    }

    return sorted(mergedRows, by: \.device)
  }
}

/// One row of one Pi-hole list.
struct DeviceTotal: Equatable, Sendable {
  let name: String?
  let ipAddress: String
  let count: Int

  init(name: String?, ipAddress: String, count: Int) {
    self.name = name?.isEmpty == true ? nil : name
    self.ipAddress = ipAddress
    self.count = count
  }
}

/// A merged device row, with its server when the IP can mean another device on another server.
public struct MergedDeviceQueryCount: Equatable, Sendable {
  public let device: DeviceQueryCount
  /// Set when the row belongs to one server only because its IP can mean another device on another server.
  public let serverID: UUID?
}

extension DeviceQueryCount {
  private static let serverLocalIPs: Set<String> = ["::1", "::"]

  private static func isServerLocal(_ address: String) -> Bool {
    // `::` is Pi-hole's internal client, named `pi.hole` on every server.
    address.hasPrefix("127.") || serverLocalIPs.contains(address)
  }

  private static func summedDevice(
    rows: [(serverID: UUID, device: DeviceQueryCount)], address: String, name: String?
  ) -> DeviceQueryCount {
    var totalQueries = 0
    var totalBlocked = 0
    for row in rows {
      totalQueries = saturatedSum(totalQueries, row.device.totalQueries)
      totalBlocked = saturatedSum(totalBlocked, row.device.totalBlocked)
    }
    return DeviceQueryCount(name: name, ipAddress: address, totalQueries: totalQueries, totalBlocked: totalBlocked)
  }

  private static func saturatedSum(_ lhs: Int, _ rhs: Int) -> Int {
    let (sum, overflow) = lhs.addingReportingOverflow(rhs)
    return overflow ? Int.max : sum
  }

  private static func sorted<Row>(
    _ rows: [Row], by device: KeyPath<Row, DeviceQueryCount>
  ) -> [Row] {
    let ranked = rows.enumerated().sorted { lhs, rhs in
      let left = lhs.element[keyPath: device]
      let right = rhs.element[keyPath: device]
      if left.totalQueries != right.totalQueries {
        return left.totalQueries > right.totalQueries
      }
      if left.ipAddress != right.ipAddress {
        return left.ipAddress < right.ipAddress
      }
      return lhs.offset < rhs.offset
    }
    return ranked.map(\.element)
  }
}
