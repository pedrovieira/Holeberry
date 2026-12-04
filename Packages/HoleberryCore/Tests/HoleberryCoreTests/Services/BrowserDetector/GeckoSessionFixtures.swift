import Compression
import Foundation

/// Builds Gecko sessionstore payloads for tests.
enum GeckoSessionFixtures {
  /// A sessionstore document with one tab per window.
  static func sessionJSON(windowURLs: [String], selectedWindow: Int) -> Data {
    let windows: [[String: Any]] = windowURLs.map { url in
      [
        "tabs": [["selected": 1, "index": 1, "entries": [["url": url]]]],
        "selected": 1
      ]
    }
    let root: [String: Any] = ["windows": windows, "selectedWindow": selectedWindow]
    return (try? JSONSerialization.data(withJSONObject: root)) ?? Data()
  }

  /// Wraps JSON in the mozLz4 container: magic, little-endian size, LZ4 raw block.
  static func mozLz4(_ json: Data) -> Data {
    var data = Data("mozLz40\0".utf8)
    var size = UInt32(json.count).littleEndian
    withUnsafeBytes(of: &size) { data.append(contentsOf: $0) }

    let capacity = json.count + json.count / 255 + 16
    var destination = [UInt8](repeating: 0, count: capacity)
    let encodedSize = json.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
      guard let srcBase = src.baseAddress else { return 0 }
      return compression_encode_buffer(
        &destination,
        destination.count,
        srcBase,
        json.count,
        nil,
        COMPRESSION_LZ4_RAW
      )
    }
    data.append(contentsOf: destination.prefix(encodedSize))
    return data
  }
}
