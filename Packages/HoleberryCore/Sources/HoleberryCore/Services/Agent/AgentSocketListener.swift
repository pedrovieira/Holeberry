import Darwin
import Foundation
import OSLog

/// Why the socket listener did not start.
public enum AgentSocketError: Error, Equatable, Sendable {
  case pathTooLong
  case inUse
  case system(Int32)
}

/// Starts and stops the Unix socket that answers `holeberry` commands.
public protocol AgentSocketListening: Sendable {
  /// Whether the listener runs and its own socket file is still at its path.
  var isAtPath: Bool { get }
  func start() throws(AgentSocketError)
  func stop()
}

/// A Unix socket listener for one request per connection.
final class AgentSocketListener: AgentSocketListening {
  private let core: AgentSocketCore

  init(
    path: String,
    verifier: any PeerVerifying,
    readTimeout: TimeInterval = 5,
    keepOpenTimeout: TimeInterval = 5,
    maximumConnections: Int = 32,
    handler: @escaping @Sendable (AgentRequest) async -> AgentReply
  ) {
    core = AgentSocketCore(
      path: path,
      verifier: verifier,
      readTimeout: readTimeout,
      keepOpenTimeout: keepOpenTimeout,
      maximumConnections: maximumConnections,
      handler: handler
    )
  }

  var isAtPath: Bool { core.isAtPath }

  func start() throws(AgentSocketError) {
    try core.start()
  }

  func stop() {
    core.stop()
  }

  deinit {
    core.stop()
  }
}

private struct SocketIdentity: Equatable, Sendable {
  let device: dev_t
  let inode: ino_t
}

private struct RunningInfo {
  let source: (any DispatchSourceRead)?
  let identity: SocketIdentity?
}

private struct ListenerState: Sendable {
  var isRunning = false
  var generation: UInt64 = 0
  var source: (any DispatchSourceRead)?
  var identity: SocketIdentity?
  var connections: Set<Int32> = []
}

final class AgentSocketCore: Sendable {
  let path: String
  let verifier: any PeerVerifying
  let readTimeout: TimeInterval
  let keepOpenTimeout: TimeInterval
  let maximumConnections: Int
  let handler: @Sendable (AgentRequest) async -> AgentReply
  let connectionQueue = DispatchQueue(
    label: "me.pedrovieira.holeberry.agent.socket.connections", attributes: .concurrent
  )
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "agent")
  private let state = OSAllocatedUnfairLock(initialState: ListenerState())
  private let lifecycleQueue = DispatchQueue(label: "me.pedrovieira.holeberry.agent.socket.lifecycle")
  private let acceptQueue = DispatchQueue(label: "me.pedrovieira.holeberry.agent.socket.accept")

  init(
    path: String,
    verifier: any PeerVerifying,
    readTimeout: TimeInterval,
    keepOpenTimeout: TimeInterval,
    maximumConnections: Int,
    handler: @escaping @Sendable (AgentRequest) async -> AgentReply
  ) {
    self.path = path
    self.verifier = verifier
    self.readTimeout = readTimeout
    self.keepOpenTimeout = keepOpenTimeout
    self.maximumConnections = maximumConnections
    self.handler = handler
  }

  func start() throws(AgentSocketError) {
    var result: Result<Void, AgentSocketError> = .success(())
    lifecycleQueue.sync {
      do {
        try startOnQueue()
        result = .success(())
      } catch let error as AgentSocketError {
        result = .failure(error)
      } catch {
        result = .failure(.system(EIO))
      }
    }
    if case .failure(let error) = result {
      throw error
    }
  }

  func stop() {
    lifecycleQueue.sync { stopOnQueue() }
  }

  var isAtPath: Bool {
    let identity = state.withLock { $0.isRunning ? $0.identity : nil }
    return identity.map { socketFileMatches($0) } ?? false
  }

  func registerConnection(_ descriptor: Int32, generation: UInt64) -> Bool {
    state.withLock { state in
      guard state.isRunning, state.generation == generation else { return false }
      guard state.connections.count < maximumConnections else { return false }
      state.connections.insert(descriptor)
      return true
    }
  }

  func closeConnection(_ descriptor: Int32) {
    state.withLock { state in
      guard state.connections.remove(descriptor) != nil else { return }
      _ = Darwin.close(descriptor)
    }
  }

  func logErrno(_ value: Int32) {
    logger.error("errno \(value, privacy: .public)")
  }

  private func startOnQueue() throws(AgentSocketError) {
    if state.withLock({ $0.isRunning }) {
      return
    }
    let bytes = Array(path.utf8)
    let maximumPathBytes = MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1
    guard bytes.count <= maximumPathBytes else {
      throw .pathTooLong
    }
    try ensureFolder()
    let address = makeAddress(bytes: bytes)
    try clearDeadSocketIfPresent(address: address)
    let listening = try createListeningSocket(address: address)
    let generation = state.withLock { state -> UInt64 in
      state.generation &+= 1
      state.isRunning = true
      state.identity = listening.identity
      return state.generation
    }
    let source = DispatchSource.makeReadSource(fileDescriptor: listening.descriptor, queue: acceptQueue)
    source.setEventHandler { [weak self] in
      self?.acceptConnections(descriptor: listening.descriptor, generation: generation)
    }
    source.setCancelHandler {
      _ = Darwin.close(listening.descriptor)
    }
    state.withLock { $0.source = source }
    source.resume()
    logger.info("start")
  }

  private func stopOnQueue() {
    let info = state.withLock { state -> RunningInfo? in
      guard state.isRunning else { return nil }
      state.isRunning = false
      state.generation &+= 1
      let source = state.source
      state.source = nil
      let identity = state.identity
      state.identity = nil
      for descriptor in state.connections {
        _ = shutdown(descriptor, SHUT_RDWR)
      }
      return RunningInfo(source: source, identity: identity)
    }
    guard let info else { return }
    info.source?.cancel()
    if let identity = info.identity {
      removeSocketFile(matching: identity)
    }
    logger.info("stop")
  }

  private func ensureFolder() throws(AgentSocketError) {
    let folder = URL(fileURLWithPath: path).deletingLastPathComponent().path
    if mkdir(folder, 0o700) != 0 {
      let error = errno
      guard error == EEXIST else {
        logErrno(error)
        throw .system(error)
      }
    }
    var info = stat()
    guard stat(folder, &info) == 0 else {
      let error = errno
      logErrno(error)
      throw .system(error)
    }
    guard (info.st_mode & S_IFMT) == S_IFDIR else {
      throw .system(ENOTDIR)
    }
    guard chmod(folder, 0o700) == 0 else {
      let error = errno
      logErrno(error)
      throw .system(error)
    }
  }

  private func makeAddress(bytes: [UInt8]) -> sockaddr_un {
    var address = sockaddr_un()
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutablePointer(to: &address.sun_path) { pointer in
      pointer.withMemoryRebound(to: UInt8.self, capacity: bytes.count + 1) { buffer in
        for (index, byte) in bytes.enumerated() {
          buffer[index] = byte
        }
        buffer[bytes.count] = 0
      }
    }
    return address
  }

  private func clearDeadSocketIfPresent(address: sockaddr_un) throws(AgentSocketError) {
    var info = stat()
    if lstat(path, &info) != 0 {
      let error = errno
      guard error == ENOENT else {
        logErrno(error)
        throw .system(error)
      }
      return
    }
    guard (info.st_mode & S_IFMT) == S_IFSOCK else {
      throw .system(ENOTSOCK)
    }
    let probe = socket(AF_UNIX, SOCK_STREAM, 0)
    guard probe >= 0 else {
      let error = errno
      logErrno(error)
      throw .system(error)
    }
    defer { _ = Darwin.close(probe) }
    var mutableAddress = address
    if connectUnixSocket(probe, address: &mutableAddress) == 0 {
      throw .inUse
    }
    let error = errno
    guard error == ECONNREFUSED else {
      logErrno(error)
      throw .system(error)
    }
    if unlink(path) != 0 {
      let unlinkError = errno
      guard unlinkError == ENOENT else {
        logErrno(unlinkError)
        throw .system(unlinkError)
      }
    }
  }

  private func createListeningSocket(
    address: sockaddr_un
  ) throws(AgentSocketError) -> (descriptor: Int32, identity: SocketIdentity) {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else {
      let error = errno
      logErrno(error)
      throw .system(error)
    }
    guard setCloseOnExec(descriptor) else {
      return try failBeforeBind(descriptor: descriptor, error: errno)
    }
    guard setNoSigPipe(descriptor) else {
      return try failBeforeBind(descriptor: descriptor, error: errno)
    }
    guard setNonBlocking(descriptor) else {
      return try failBeforeBind(descriptor: descriptor, error: errno)
    }
    var mutableAddress = address
    guard bindUnixSocket(descriptor, address: &mutableAddress) == 0 else {
      return try failBeforeBind(descriptor: descriptor, error: errno)
    }
    var info = stat()
    guard lstat(path, &info) == 0 else {
      let error = errno
      _ = Darwin.close(descriptor)
      _ = unlink(path)
      logErrno(error)
      throw .system(error)
    }
    let identity = SocketIdentity(device: info.st_dev, inode: info.st_ino)
    guard chmod(path, 0o600) == 0 else {
      let error = errno
      cleanupAfterBind(descriptor: descriptor, identity: identity)
      logErrno(error)
      throw .system(error)
    }
    guard listen(descriptor, SOMAXCONN) == 0 else {
      let error = errno
      cleanupAfterBind(descriptor: descriptor, identity: identity)
      logErrno(error)
      throw .system(error)
    }
    return (descriptor, identity)
  }

  private func failBeforeBind(
    descriptor: Int32,
    error: Int32
  ) throws(AgentSocketError) -> (descriptor: Int32, identity: SocketIdentity) {
    _ = Darwin.close(descriptor)
    logErrno(error)
    throw .system(error)
  }

  private func cleanupAfterBind(descriptor: Int32, identity: SocketIdentity) {
    _ = Darwin.close(descriptor)
    removeSocketFile(matching: identity)
  }

  private func socketFileMatches(_ identity: SocketIdentity) -> Bool {
    var info = stat()
    guard lstat(path, &info) == 0 else { return false }
    return info.st_dev == identity.device && info.st_ino == identity.inode
  }

  private func removeSocketFile(matching identity: SocketIdentity) {
    guard socketFileMatches(identity) else { return }
    _ = unlink(path)
  }

  private func acceptConnections(descriptor: Int32, generation: UInt64) {
    while true {
      let active = state.withLock {
        $0.isRunning && $0.generation == generation
      }
      guard active else { return }
      let client = accept(descriptor, nil, nil)
      if client < 0 {
        let error = errno
        if error == EINTR { continue }
        if error == EAGAIN || error == EWOULDBLOCK { return }
        if error == EBADF || error == EINVAL { return }
        logErrno(error)
        // A waiting connection stays queued on EMFILE/ENFILE, so avoid an immediate refire loop.
        usleep(100_000)
        return
      }
      guard configureAccepted(client) else {
        _ = Darwin.close(client)
        continue
      }
      if registerConnection(client, generation: generation) {
        connectionQueue.async { [self] in
          processConnection(descriptor: client)
        }
      } else {
        _ = Darwin.close(client)
      }
    }
  }

  private func configureAccepted(_ descriptor: Int32) -> Bool {
    if !setCloseOnExec(descriptor) {
      logErrno(errno)
      return false
    }
    if !setNonBlocking(descriptor) {
      logErrno(errno)
      return false
    }
    if !setNoSigPipe(descriptor) {
      logErrno(errno)
      return false
    }
    return true
  }
}
