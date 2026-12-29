import Darwin
import Foundation
import Security

/// Decides whether a connected socket comes from a trusted process.
public protocol PeerVerifying: Sendable {
  func accepts(socket: Int32) -> Bool
}

/// Accepts a socket only from the same user and a process signed by the app's team.
public struct SignedPeerVerifier: PeerVerifying {
  private let expectedIdentifier: String?

  public init(expectedIdentifier: String) {
    self.expectedIdentifier = Self.validatedIdentifier(expectedIdentifier)
  }

  public func accepts(socket: Int32) -> Bool {
    guard sameUserPeer(socket: socket),
      let expectedIdentifier,
      let token = Self.peerAuditToken(socket: socket),
      let team = Self.ownTeamIdentifier(),
      let requirementText = Self.requirementText(identifier: expectedIdentifier, team: team)
    else {
      return false
    }
    return Self.signatureMatches(auditToken: token, requirementText: requirementText)
  }

  static func signatureMatches(auditToken: Data, requirementText: String) -> Bool {
    let attributes = [kSecGuestAttributeAudit as String: auditToken] as CFDictionary
    var guest: SecCode?
    guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess,
      let guest
    else {
      return false
    }
    var requirement: SecRequirement?
    guard
      SecRequirementCreateWithString(requirementText as CFString, [], &requirement) == errSecSuccess,
      let requirement
    else {
      return false
    }
    return SecCodeCheckValidity(guest, [], requirement) == errSecSuccess
  }

  static func validatedTeamIdentifier(_ team: String?) -> String? {
    guard let team, !team.isEmpty,
      team.unicodeScalars.allSatisfy(isASCIIAlphaNumeric)
    else {
      return nil
    }
    return team
  }

  static func validatedIdentifier(_ identifier: String) -> String? {
    guard !identifier.isEmpty else { return nil }
    let allowed = identifier.unicodeScalars.allSatisfy { scalar in
      isASCIIAlphaNumeric(scalar) || scalar == "." || scalar == "-"
    }
    return allowed ? identifier : nil
  }

  static func requirementText(identifier: String, team: String) -> String? {
    guard let identifier = validatedIdentifier(identifier),
      let team = validatedTeamIdentifier(team)
    else {
      return nil
    }
    return
      "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
  }

  static func peerAuditToken(socket: Int32) -> Data? {
    var token = audit_token_t()
    var length = socklen_t(MemoryLayout<audit_token_t>.size)
    let result = withUnsafeMutablePointer(to: &token) { pointer in
      getsockopt(
        socket,
        SOL_LOCAL,
        LOCAL_PEERTOKEN,
        pointer,
        &length
      )
    }
    guard result == 0, length == socklen_t(MemoryLayout<audit_token_t>.size) else {
      return nil
    }
    return withUnsafeBytes(of: &token) { Data($0) }
  }

  private static func ownTeamIdentifier() -> String? {
    var code: SecCode?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
    var staticCode: SecStaticCode?
    guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
      return nil
    }
    var information: CFDictionary?
    let signingFlags = SecCSFlags(rawValue: kSecCSSigningInformation)
    guard
      SecCodeCopySigningInformation(staticCode, signingFlags, &information) == errSecSuccess,
      let information
    else {
      return nil
    }
    let dictionary = information as NSDictionary
    guard let team = dictionary[kSecCodeInfoTeamIdentifier] as? String else { return nil }
    return validatedTeamIdentifier(team)
  }
}

private func sameUserPeer(socket: Int32) -> Bool {
  var uid: uid_t = 0
  var gid: gid_t = 0
  guard getpeereid(socket, &uid, &gid) == 0 else { return false }
  return uid == geteuid()
}

private func isASCIIAlphaNumeric(_ scalar: UnicodeScalar) -> Bool {
  switch scalar.value {
  case 48...57, 65...90, 97...122:
    return true
  default:
    return false
  }
}

#if DEBUG
  /// Debug builds and the test command are not signed with a team, so debug runs
  /// check only the user ID.
  public struct SameUserPeerVerifier: PeerVerifying {
    public init() {}

    public func accepts(socket: Int32) -> Bool {
      sameUserPeer(socket: socket)
    }
  }
#endif
