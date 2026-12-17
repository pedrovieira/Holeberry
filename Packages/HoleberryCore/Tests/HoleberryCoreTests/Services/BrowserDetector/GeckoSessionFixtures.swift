import Compression
import Foundation

/// Builds Gecko sessionstore payloads for tests.
enum GeckoSessionFixtures {
  /// The 8-byte magic that starts an encrypted session file.
  static let encryptedMagic = Data("mozEnc0\0".utf8)

  /// One window with one tab per URL. Every tab sits on its only history entry.
  static func window(urls: [String], selected: Int, zIndex: Int? = nil) -> [String: Any] {
    let tabs: [[String: Any]] = urls.map { url in
      ["selected": 1, "index": 1, "entries": [["url": url]]]
    }
    var window: [String: Any] = ["tabs": tabs, "selected": selected]
    if let zIndex {
      window["zIndex"] = zIndex
    }
    return window
  }

  /// A plain JSON sessionstore document with the given windows.
  static func session(windows: [[String: Any]], selectedWindow: Int) -> Data {
    let root: [String: Any] = ["windows": windows, "selectedWindow": selectedWindow]
    return (try? JSONSerialization.data(withJSONObject: root)) ?? Data()
  }

  /// A sessionstore document with one tab per window.
  static func sessionJSON(windowURLs: [String], selectedWindow: Int) -> Data {
    let windows = windowURLs.map { url in
      window(urls: [url], selected: 1)
    }
    return session(windows: windows, selectedWindow: selectedWindow)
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
