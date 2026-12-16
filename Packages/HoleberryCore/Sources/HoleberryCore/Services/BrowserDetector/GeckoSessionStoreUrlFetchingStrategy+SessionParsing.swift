import Compression
import Foundation

extension GeckoSessionStoreUrlFetchingStrategy {
  // MARK: - Session store parsing

  /// The 8-byte magic that starts an encrypted session file.
  private static let encryptedMagic = Data("mozEnc0\0".utf8)

  /// Larger than any real session; a corrupt header must not request a huge buffer.
  static let maxUncompressedSessionSize: UInt32 = 256 * 1024 * 1024

  /// Whether the data is an encrypted session file.
  static func isEncrypted(_ data: Data) -> Bool {
    data.starts(with: encryptedMagic)
  }

  /// Extracts the active tab's URL from a Gecko sessionstore file (mozLz4 or plain JSON).
  /// - Parameter data: Raw file data.
  /// - Returns: The URL string of the active tab, or `nil` if parsing fails.
  static func extractURL(from data: Data) -> String? {
    sessionDocument(from: data).flatMap(activeTabURL(inSession:))
  }

  /// Parses a Gecko sessionstore file into its JSON object.
  /// - Parameter data: Raw file data.
  /// - Returns: The session document, or `nil` if the file is encrypted, malformed, or not a JSON object.
  static func sessionDocument(from data: Data) -> [String: Any]? {
    guard let json = decodeSessionStore(data),
      let document = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
    else {
      return nil
    }
    return document
  }

  /// Decodes a Gecko sessionstore file: a mozLz4 container or plain JSON.
  /// - Parameter data: Raw file data.
  /// - Returns: The JSON bytes, or `nil` if the file is encrypted or a mozLz4 container is malformed.
  static func decodeSessionStore(_ data: Data) -> Data? {
    guard !isEncrypted(data) else {
      return nil
    }
    // mozLZ4 header: 8 bytes magic "mozLz40\0" + 4 bytes uint32 LE uncompressed size = 12 bytes total
    let magic = Data("mozLz40\0".utf8)
    guard data.starts(with: magic) else {
      // Plain JSON session file (Pale Moon, SeaMonkey).
      return data
    }
    guard data.count > 12 else {
      return nil
    }

    let uncompressedSize = data.subdata(in: 8..<12).withUnsafeBytes {
      UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))
    }
    guard uncompressedSize > 0, uncompressedSize <= Self.maxUncompressedSessionSize else {
      return nil
    }
    let compressedPayload = data.dropFirst(12)

    // Decompress using Apple's Compression framework (LZ4 raw block format)
    let destinationBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Int(uncompressedSize))
    defer { destinationBuffer.deallocate() }

    let actualSize = compressedPayload.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
      guard let srcBase = src.baseAddress else { return 0 }
      return compression_decode_buffer(
        destinationBuffer,
        Int(uncompressedSize),
        srcBase,
        compressedPayload.count,
        nil,
        COMPRESSION_LZ4_RAW
      )
    }

    guard actualSize > 0, actualSize == Int(uncompressedSize) else {
      return nil
    }

    return Data(bytes: destinationBuffer, count: actualSize)
  }

  /// Picks the window whose active tab the user is looking at.
  ///
  /// Firefox assigns `zIndex` over every window, private windows included, and then
  /// removes the private ones from the document. A private top window therefore
  /// leaves no window with `zIndex == 1`, and `selectedWindow` points at a wrong
  /// window, so `zIndex` wins whenever any window carries it.
  /// - Parameter session: Decoded sessionstore document.
  /// - Returns: The active window, or `nil` if none can be picked.
  static func activeWindow(in session: [String: Any]) -> [String: Any]? {
    guard let windows = session["windows"] as? [[String: Any]] else {
      return nil
    }

    var hasIndexedWindow = false
    for window in windows {
      guard let zIndex = window["zIndex"] as? Int else { continue }
      hasIndexedWindow = true
      if zIndex == 1 {
        return window
      }
    }
    if hasIndexedWindow {
      return nil
    }

    // SeaMonkey writes 0 when no window was active at save time; use the first window.
    guard let selectedIndex = session["selectedWindow"] as? Int else {
      return nil
    }
    let windowIndex = selectedIndex == 0 ? 1 : selectedIndex
    guard windowIndex > 0, windowIndex <= windows.count else {
      return nil
    }
    return windows[windowIndex - 1]
  }

  /// Extracts the active tab's URL from a Gecko sessionstore document.
  /// - Parameter session: Decoded sessionstore document.
  /// - Returns: The URL string of the active tab, or `nil` if parsing fails.
  static func activeTabURL(inSession session: [String: Any]) -> String? {
    // 1-based indexing for tab selected and tab index
    guard let window = activeWindow(in: session),
      let tabs = window["tabs"] as? [[String: Any]],
      let selectedTabIndex = window["selected"] as? Int,
      selectedTabIndex > 0,
      selectedTabIndex <= tabs.count
    else {
      return nil
    }

    let tab = tabs[selectedTabIndex - 1]
    guard let entries = tab["entries"] as? [[String: Any]] else {
      return nil
    }
    let activeIndex = (tab["index"] as? Int) ?? 1
    guard activeIndex > 0, activeIndex <= entries.count else {
      return nil
    }

    let entry = entries[activeIndex - 1]
    return entry["url"] as? String
  }
}
