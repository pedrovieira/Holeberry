import Darwin
import Foundation

private let clientQueue = DispatchQueue(
  label: "me.pedrovieira.holeberry.tests.agent.client",
  attributes: .concurrent
)

// A busy machine can pause the test run for several seconds.
let awaitedEventTimeout: TimeInterval = 30

enum TestClientError: Error {
  case system(Int32)
  case timeout
  case unexpectedEOF
}

struct ReadCheckResult: Sendable {
  let line: Data
  let closedWhileWaiting: Bool
}

struct TestSocketClient: Sendable {
  let fd: Int32

  static func connect(to path: String) async throws -> TestSocketClient {
    let descriptor = try await runOnClientQueue {
      try openAndConnect(path: path)
    }
    return TestSocketClient(fd: descriptor)
  }

  static func connect(to path: String, sending data: Data) async throws -> TestSocketClient {
    let descriptor = try await runOnClientQueue {
      let descriptor = try openAndConnect(path: path)
      do {
        try writeAll(fd: descriptor, data: data)
        return descriptor
      } catch {
        _ = Darwin.close(descriptor)
        throw error
      }
    }
    return TestSocketClient(fd: descriptor)
  }

  func writeReadCheckOpenAndWrite(
    request: Data,
    ignored: Data,
    timeout: TimeInterval = awaitedEventTimeout
  ) async throws -> ReadCheckResult {
    let descriptor = fd
    return try await runOnClientQueue {
      try writeAll(fd: descriptor, data: request)
      let line = try clientReadLine(fd: descriptor, timeout: timeout)
      let closedWhileWaiting = clientWaitForClose(fd: descriptor, timeout: 0.3)
      if closedWhileWaiting {
        return ReadCheckResult(line: line, closedWhileWaiting: true)
      }
      try writeAll(fd: descriptor, data: ignored)
      return ReadCheckResult(line: line, closedWhileWaiting: false)
    }
  }

  func write(_ data: Data) async throws {
    let descriptor = fd
    try await runOnClientQueue {
      try writeAll(fd: descriptor, data: data)
    }
  }

  func writeByte(_ byte: UInt8) async throws {
    try await write(Data([byte]))
  }

  func shutdownWrite() async throws {
    let descriptor = fd
    try await runOnClientQueue {
      guard Darwin.shutdown(descriptor, SHUT_WR) == 0 else {
        throw TestClientError.system(errno)
      }
    }
  }

  func readLine(timeout: TimeInterval = awaitedEventTimeout) async throws -> Data {
    let descriptor = fd
    return try await runOnClientQueue {
      try clientReadLine(fd: descriptor, timeout: timeout)
    }
  }

  func isClosed() async -> Bool {
    let descriptor = fd
    return await (try? runOnClientQueue { clientIsPeerClosed(fd: descriptor) }) ?? true
  }

  func waitForClose(timeout: TimeInterval = awaitedEventTimeout) async -> Bool {
    let descriptor = fd
    return await
      (try? runOnClientQueue {
        clientWaitForClose(fd: descriptor, timeout: timeout)
      }) ?? false
  }

  func waitForPeerCloseWithoutReading(timeout: TimeInterval = awaitedEventTimeout) async -> Bool {
    let descriptor = fd
    return await
      (try? runOnClientQueue {
        let deadline = monotonicDeadline(after: timeout)
        while true {
          let now = DispatchTime.now().uptimeNanoseconds
          if now >= deadline { return false }
          let remaining = deadline - now
          let milliseconds = (remaining + 999_999) / 1_000_000
          let pollTimeout = Int32(min(milliseconds, 50))
          var entry = pollfd(fd: descriptor, events: Int16(POLLHUP), revents: 0)
          let result = poll(&entry, 1, pollTimeout)
          if result > 0 { return (entry.revents & Int16(POLLHUP)) != 0 }
          if result == 0 { continue }
          if errno == EINTR { continue }
          return false
        }
      }) ?? false
  }

  func waitForCloseWhileReadingSlowly(timeout: TimeInterval = awaitedEventTimeout) async -> Bool {
    let descriptor = fd
    return await
      (try? runOnClientQueue {
        readSlowlyUntilClose(fd: descriptor, timeout: timeout)
      }) ?? false
  }

  func close() {
    _ = Darwin.close(fd)
  }
}

func runOnClientQueue<T: Sendable>(
  _ operation: @escaping @Sendable () throws -> T
) async throws -> T {
  try await withCheckedThrowingContinuation { continuation in
    clientQueue.async {
      do {
        continuation.resume(returning: try operation())
      } catch {
        continuation.resume(throwing: error)
      }
    }
  }
}

func unixAddress(path: String) throws -> sockaddr_un {
  let bytes = Array(path.utf8)
  let capacity = MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1
  guard bytes.count <= capacity else {
    throw TestClientError.system(ENAMETOOLONG)
  }
  var address = sockaddr_un()
  address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
  address.sun_family = sa_family_t(AF_UNIX)
  withUnsafeMutablePointer(to: &address.sun_path) { pointer in
    pointer.withMemoryRebound(to: UInt8.self, capacity: capacity + 1) { buffer in
      for (index, byte) in bytes.enumerated() {
        buffer[index] = byte
      }
      buffer[bytes.count] = 0
    }
  }
  return address
}

private func openAndConnect(path: String) throws -> Int32 {
  let fd = socket(AF_UNIX, SOCK_STREAM, 0)
  guard fd >= 0 else {
    throw TestClientError.system(errno)
  }
  do {
    var noSigPipe: Int32 = 1
    guard
      setsockopt(
        fd,
        SOL_SOCKET,
        SO_NOSIGPIPE,
        &noSigPipe,
        socklen_t(MemoryLayout<Int32>.size)
      ) == 0
    else {
      throw TestClientError.system(errno)
    }
    var address = try unixAddress(path: path)
    let result = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
        connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard result == 0 else {
      throw TestClientError.system(errno)
    }
    let flags = fcntl(fd, F_GETFL, 0)
    guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
      throw TestClientError.system(errno)
    }
    return fd
  } catch {
    _ = Darwin.close(fd)
    throw error
  }
}

private func writeAll(fd: Int32, data: Data) throws {
  var offset = 0
  let deadline = monotonicDeadline(after: awaitedEventTimeout)
  while offset < data.count {
    let written = data.withUnsafeBytes { buffer -> Int in
      guard let base = buffer.baseAddress else { return -1 }
      return Darwin.write(fd, base.advanced(by: offset), data.count - offset)
    }
    if written > 0 {
      offset += written
      continue
    }
    if written == 0 {
      throw TestClientError.unexpectedEOF
    }
    let error = errno
    if error == EINTR {
      continue
    }
    if error == EAGAIN || error == EWOULDBLOCK {
      guard waitForPoll(fd: fd, events: Int16(POLLOUT), deadline: deadline) else {
        throw TestClientError.timeout
      }
      continue
    }
    throw TestClientError.system(error)
  }
}

private func clientReadLine(fd: Int32, timeout: TimeInterval) throws -> Data {
  let deadline = monotonicDeadline(after: timeout)
  var data = Data()
  var chunk = [UInt8](repeating: 0, count: 4096)
  while true {
    guard waitForPoll(fd: fd, events: Int16(POLLIN), deadline: deadline) else {
      throw TestClientError.timeout
    }
    let count = chunk.withUnsafeMutableBytes { buffer -> Int in
      guard let base = buffer.baseAddress else { return -1 }
      return Darwin.read(fd, base, buffer.count)
    }
    if count > 0 {
      let slice = chunk[0..<count]
      if let newline = slice.firstIndex(of: 0x0A) {
        data.append(contentsOf: chunk[0...newline])
        return data
      }
      data.append(contentsOf: slice)
    } else if count == 0 {
      throw TestClientError.unexpectedEOF
    } else {
      let error = errno
      if error == EINTR || error == EAGAIN || error == EWOULDBLOCK {
        continue
      }
      throw TestClientError.system(error)
    }
  }
}

private enum SlowReadState {
  case closed
  case open
  case failed
}

private func readSlowChunk(fd: Int32, buffer: inout [UInt8]) -> SlowReadState {
  let count = buffer.withUnsafeMutableBytes { raw -> Int in
    guard let base = raw.baseAddress else { return -1 }
    return Darwin.read(fd, base, raw.count)
  }
  if count == 0 { return .closed }
  if count > 0 { return .open }
  let error = errno
  if error == ECONNRESET || error == EPIPE { return .closed }
  if error == EINTR || error == EAGAIN || error == EWOULDBLOCK { return .open }
  return .failed
}

private func readSlowlyUntilClose(fd: Int32, timeout: TimeInterval) -> Bool {
  let deadline = monotonicDeadline(after: timeout)
  var buffer = [UInt8](repeating: 0, count: 4096)
  while true {
    let now = DispatchTime.now().uptimeNanoseconds
    if now >= deadline { return false }
    let remaining = deadline - now
    let milliseconds = (remaining + 999_999) / 1_000_000
    let pollTimeout = Int32(min(milliseconds, UInt64(Int32.max)))
    var entry = pollfd(fd: fd, events: Int16(POLLIN | POLLHUP), revents: 0)
    let result = poll(&entry, 1, pollTimeout)
    if result < 0 {
      if errno == EINTR { continue }
      return false
    }
    if result == 0 { continue }
    if (entry.revents & Int16(POLLHUP)) != 0 { return true }
    guard (entry.revents & Int16(POLLIN)) != 0 else { continue }
    switch readSlowChunk(fd: fd, buffer: &buffer) {
    case .closed:
      return true
    case .failed:
      return false
    case .open:
      usleep(50_000)
    }
  }
}

private func clientIsPeerClosed(fd: Int32) -> Bool {
  var byte: UInt8 = 0
  let count = Darwin.recv(fd, &byte, 1, MSG_PEEK)
  if count == 0 {
    return true
  }
  if count < 0 {
    let error = errno
    if error == EINTR || error == EAGAIN || error == EWOULDBLOCK {
      return false
    }
    return true
  }
  return false
}

private func clientWaitForClose(fd: Int32, timeout: TimeInterval) -> Bool {
  let deadline = monotonicDeadline(after: timeout)
  var chunk = [UInt8](repeating: 0, count: 128)
  while true {
    guard waitForPoll(fd: fd, events: Int16(POLLIN), deadline: deadline) else {
      return false
    }
    let count = chunk.withUnsafeMutableBytes { buffer -> Int in
      guard let base = buffer.baseAddress else { return -1 }
      return Darwin.read(fd, base, buffer.count)
    }
    if count == 0 {
      return true
    }
    if count > 0 {
      continue
    }
    let error = errno
    if error == EINTR || error == EAGAIN || error == EWOULDBLOCK {
      continue
    }
    if error == ECONNRESET || error == EPIPE {
      return true
    }
    return false
  }
}

private func monotonicDeadline(after timeout: TimeInterval) -> UInt64 {
  let nanoseconds = max(0, timeout) * 1_000_000_000
  let increment = UInt64(min(nanoseconds, Double(UInt64.max / 2)))
  return DispatchTime.now().uptimeNanoseconds &+ increment
}

private func waitForPoll(fd: Int32, events: Int16, deadline: UInt64) -> Bool {
  while true {
    let now = DispatchTime.now().uptimeNanoseconds
    if now >= deadline {
      return false
    }
    let remaining = deadline - now
    let milliseconds = (remaining + 999_999) / 1_000_000
    let timeout = Int32(min(milliseconds, UInt64(Int32.max)))
    var descriptor = pollfd(fd: fd, events: events, revents: 0)
    let result = poll(&descriptor, 1, timeout)
    if result > 0 {
      return true
    }
    if result == 0 {
      continue
    }
    if errno == EINTR {
      continue
    }
    return false
  }
}

func makeSocketPath() -> String {
  "/tmp/holeberry-agent-\(UUID().uuidString)/agent.sock"
}

func makeListeningUnixSocket(path: String) throws -> Int32 {
  let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
  guard descriptor >= 0 else {
    throw TestClientError.system(errno)
  }
  do {
    var address = try unixAddress(path: path)
    let result = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
        Darwin.bind(descriptor, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard result == 0 else {
      throw TestClientError.system(errno)
    }
    guard Darwin.listen(descriptor, 1) == 0 else {
      throw TestClientError.system(errno)
    }
    return descriptor
  } catch {
    _ = Darwin.close(descriptor)
    throw error
  }
}

func acceptWithDeadline(
  listeningDescriptor: Int32,
  timeout: TimeInterval = awaitedEventTimeout
) throws -> Int32 {
  let deadline = monotonicDeadline(after: timeout)
  guard waitForPoll(fd: listeningDescriptor, events: Int16(POLLIN), deadline: deadline) else {
    throw TestClientError.timeout
  }
  let accepted = Darwin.accept(listeningDescriptor, nil, nil)
  guard accepted >= 0 else {
    throw TestClientError.system(errno)
  }
  return accepted
}

func stopProcessAndWait(_ process: Process) async {
  if process.isRunning {
    process.terminate()
  }
  await withCheckedContinuation { continuation in
    DispatchQueue.global(qos: .userInitiated).async {
      process.waitUntilExit()
      continuation.resume()
    }
  }
}

func folderPath(for socketPath: String) -> String {
  (socketPath as NSString).deletingLastPathComponent
}

func removeSocketFolder(_ socketPath: String) {
  try? FileManager.default.removeItem(atPath: folderPath(for: socketPath))
}
