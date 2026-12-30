import Darwin
import Foundation

private enum RequestReadResult {
  case line(Data)
  case closed
}

extension AgentSocketCore {
  func processConnection(descriptor: Int32) {
    guard verifier.accepts(socket: descriptor) else {
      closeConnection(descriptor)
      return
    }
    switch readRequest(from: descriptor) {
    case .closed:
      closeConnection(descriptor)
    case .line(let line):
      handleLine(line, on: descriptor)
    }
  }

  private func handleLine(_ line: Data, on descriptor: Int32) {
    do {
      let request = try AgentMessageCoding.decodeRequest(from: line)
      startHandler(for: request, on: descriptor)
    } catch let error {
      deliver(.failure(error), to: descriptor)
    }
  }

  private func startHandler(for request: AgentRequest, on descriptor: Int32) {
    let handler = self.handler
    Task {
      let reply = await handler(request)
      do {
        let data = try AgentMessageCoding.encode(reply)
        self.connectionQueue.async {
          self.deliverEncoded(data, to: descriptor)
        }
      } catch {
        self.closeConnection(descriptor)
      }
    }
  }

  private func deliver(_ reply: AgentReply, to descriptor: Int32) {
    let data: Data
    do {
      data = try AgentMessageCoding.encode(reply)
    } catch {
      closeConnection(descriptor)
      return
    }
    deliverEncoded(data, to: descriptor)
  }

  private func deliverEncoded(_ data: Data, to descriptor: Int32) {
    let wrote = writeAll(data, to: descriptor)
    if wrote {
      discardUntilClosedOrTimeout(descriptor: descriptor)
    }
    closeConnection(descriptor)
  }

  private func readRequest(from descriptor: Int32) -> RequestReadResult {
    let deadline = makeDeadline(after: readTimeout)
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    let maximum = AgentMessageCoding.maximumRequestBytes
    while data.count < maximum {
      guard waitForDescriptor(descriptor, events: Int16(POLLIN), deadline: deadline) else {
        return .closed
      }
      let size = min(chunk.count, maximum - data.count)
      let count = chunk.withUnsafeMutableBytes { buffer -> Int in
        guard let base = buffer.baseAddress else { return -1 }
        return Darwin.read(descriptor, base, size)
      }
      if count > 0 {
        let slice = chunk[0..<count]
        if let newline = slice.firstIndex(of: 0x0A) {
          data.append(contentsOf: chunk[0...newline])
          return .line(data)
        }
        data.append(contentsOf: slice)
      } else if count == 0 {
        return .closed
      } else {
        let error = errno
        if error == EINTR || error == EAGAIN || error == EWOULDBLOCK {
          continue
        }
        return .closed
      }
    }
    return .line(data)
  }

  private func writeAll(_ data: Data, to descriptor: Int32) -> Bool {
    var offset = 0
    let deadline = makeDeadline(after: keepOpenTimeout)
    while offset < data.count {
      guard waitForDescriptor(descriptor, events: Int16(POLLOUT), deadline: deadline) else {
        return false
      }
      let written = data.withUnsafeBytes { buffer -> Int in
        guard let base = buffer.baseAddress else { return -1 }
        return Darwin.write(descriptor, base.advanced(by: offset), data.count - offset)
      }
      if written > 0 {
        offset += written
      } else if written == 0 {
        return false
      } else {
        let error = errno
        if error == EINTR || error == EAGAIN || error == EWOULDBLOCK {
          continue
        }
        return false
      }
    }
    return true
  }

  private func discardUntilClosedOrTimeout(descriptor: Int32) {
    let deadline = makeDeadline(after: keepOpenTimeout)
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
      guard waitForDescriptor(descriptor, events: Int16(POLLIN), deadline: deadline) else {
        return
      }
      let count = chunk.withUnsafeMutableBytes { buffer -> Int in
        guard let base = buffer.baseAddress else { return -1 }
        return Darwin.read(descriptor, base, buffer.count)
      }
      if count == 0 {
        return
      }
      if count > 0 {
        continue
      }
      let error = errno
      if error == EINTR || error == EAGAIN || error == EWOULDBLOCK {
        continue
      }
      return
    }
  }
}

private func makeDeadline(after timeout: TimeInterval) -> UInt64 {
  let nanoseconds = max(0, timeout) * 1_000_000_000
  let increment = UInt64(min(nanoseconds, Double(UInt64.max / 2)))
  return DispatchTime.now().uptimeNanoseconds &+ increment
}

private func waitForDescriptor(
  _ descriptor: Int32,
  events: Int16,
  deadline: UInt64
) -> Bool {
  while true {
    let now = DispatchTime.now().uptimeNanoseconds
    if now >= deadline {
      return false
    }
    let remaining = deadline - now
    let milliseconds = (remaining + 999_999) / 1_000_000
    let timeout = Int32(min(milliseconds, UInt64(Int32.max)))
    var descriptor = pollfd(fd: descriptor, events: events, revents: 0)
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

func setCloseOnExec(_ descriptor: Int32) -> Bool {
  let flags = fcntl(descriptor, F_GETFD, 0)
  guard flags >= 0 else { return false }
  return fcntl(descriptor, F_SETFD, flags | FD_CLOEXEC) == 0
}

func setNonBlocking(_ descriptor: Int32) -> Bool {
  let flags = fcntl(descriptor, F_GETFL, 0)
  guard flags >= 0 else { return false }
  return fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0
}

func setNoSigPipe(_ descriptor: Int32) -> Bool {
  var value: Int32 = 1
  return setsockopt(
    descriptor,
    SOL_SOCKET,
    SO_NOSIGPIPE,
    &value,
    socklen_t(MemoryLayout<Int32>.size)
  ) == 0
}

func bindUnixSocket(_ descriptor: Int32, address: inout sockaddr_un) -> Int32 {
  withUnsafePointer(to: &address) { pointer in
    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
      Darwin.bind(descriptor, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
    }
  }
}

func connectUnixSocket(_ descriptor: Int32, address: inout sockaddr_un) -> Int32 {
  withUnsafePointer(to: &address) { pointer in
    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
      Darwin.connect(descriptor, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
    }
  }
}
