import Foundation

/// Query counts for one device on one server.
public struct DeviceQueryCount: Equatable, Sendable {
  /// Pi-hole cuts the total and the blocked list separately. A limit below the
  /// number of devices can give wrong counts.
  public static let fetchLimit = 10_000

  /// `nil` when Pi-hole has no name.
  public let name: String?
  // swiftlint:disable:next identifier_name
  public let ip: String
  public let queries: Int
  public let blocked: Int

  // swiftlint:disable:next identifier_name
  public init(name: String?, ip: String, queries: Int, blocked: Int) {
    self.name = name
    self.ip = ip
    self.queries = queries
    self.blocked = blocked
  }

  /// Joins the two Pi-hole lists of one server by IP. `queries` is never lower than `blocked`.
  static func joined(total: [DeviceTotal], blocked: [DeviceTotal]) -> [DeviceQueryCount] {
    let blockedByIP = Dictionary(blocked.map { ($0.ip, $0) }) { first, _ in first }
    let totalIPs = Set(total.map(\.ip))
    var rows: [DeviceQueryCount] = []

    for item in total {
      let blockedItem = blockedByIP[item.ip]
      let blockedCount = blockedItem?.count ?? 0
      rows.append(
        DeviceQueryCount(
          name: item.name ?? blockedItem?.name,
          ip: item.ip,
          queries: max(item.count, blockedCount),
          blocked: blockedCount
        )
      )
    }

    for item in blocked where !totalIPs.contains(item.ip) {
      rows.append(
        DeviceQueryCount(
          name: item.name,
          ip: item.ip,
          queries: item.count,
          blocked: item.count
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
        if rowsByIP[device.ip] == nil {
          ipOrder.append(device.ip)
        }
        rowsByIP[device.ip, default: []].append((result.serverID, device))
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
  // swiftlint:disable:next identifier_name
  let ip: String
  let count: Int

  // swiftlint:disable:next identifier_name
  init(name: String?, ip: String, count: Int) {
    self.name = name?.isEmpty == true ? nil : name
    self.ip = ip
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
    var queries = 0
    var blocked = 0
    for row in rows {
      queries = saturatedSum(queries, row.device.queries)
      blocked = saturatedSum(blocked, row.device.blocked)
    }
    return DeviceQueryCount(name: name, ip: address, queries: queries, blocked: blocked)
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
      if left.queries != right.queries {
        return left.queries > right.queries
      }
      if left.ip != right.ip {
        return left.ip < right.ip
      }
      return lhs.offset < rhs.offset
    }
    return ranked.map(\.element)
  }
}
