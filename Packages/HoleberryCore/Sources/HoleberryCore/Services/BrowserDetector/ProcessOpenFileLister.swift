import Darwin
import Foundation

/// Lists the files a process holds open.
public protocol ProcessOpenFileListing: Sendable {
  /// Paths of the vnode files the process holds open.
  func openFilePaths(processIdentifier: pid_t) throws -> [String]
}

/// Reads open file paths through libproc. Works for same-user processes that
/// are not sandboxed.
public struct LiveProcessOpenFileLister: ProcessOpenFileListing {
  public init() {}

  public func openFilePaths(processIdentifier: pid_t) throws -> [String] {
    let bufferSize = proc_pidinfo(
      processIdentifier,
      Int32(PROC_PIDLISTFDS),
      0,
      nil,
      0
    )
    guard bufferSize > 0 else {
      throw Self.currentPOSIXError()
    }

    let capacity = Int(bufferSize)
    let buffer = UnsafeMutableRawPointer.allocate(
      byteCount: capacity,
      alignment: MemoryLayout<proc_fdinfo>.alignment
    )
    defer { buffer.deallocate() }

    let actualSize = proc_pidinfo(
      processIdentifier,
      Int32(PROC_PIDLISTFDS),
      0,
      buffer,
      Int32(capacity)
    )
    guard actualSize > 0 else {
      throw Self.currentPOSIXError()
    }

    let fileDescriptorCount = Int(actualSize) / MemoryLayout<proc_fdinfo>.size
    let fileDescriptors = buffer.bindMemory(to: proc_fdinfo.self, capacity: fileDescriptorCount)

    var paths: [String] = []
    for index in 0..<fileDescriptorCount {
      let fileDescriptor = fileDescriptors[index]
      guard fileDescriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { continue }
      guard let path = Self.vnodePath(processIdentifier: processIdentifier, fileDescriptor: fileDescriptor.proc_fd)
      else { continue }
      paths.append(path)
    }
    return paths
  }

  /// The path behind one vnode file descriptor, or `nil` when libproc returns
  /// less than the full structure.
  private static func vnodePath(processIdentifier: pid_t, fileDescriptor: Int32) -> String? {
    var info = vnode_fdinfowithpath()
    let size = MemoryLayout<vnode_fdinfowithpath>.size
    let result = proc_pidfdinfo(
      processIdentifier,
      fileDescriptor,
      Int32(PROC_PIDFDVNODEPATHINFO),
      &info,
      Int32(size)
    )
    guard Int(result) == size else { return nil }

    let path =
      withUnsafeBytes(of: info.pvip.vip_path) { raw in
        String(bytes: raw.prefix { $0 != 0 }, encoding: .utf8)
      } ?? ""
    return path.isEmpty ? nil : path
  }

  private static func currentPOSIXError() -> POSIXError {
    let code = errno
    return POSIXError(POSIXErrorCode(rawValue: code) ?? .EPERM)
  }
}
