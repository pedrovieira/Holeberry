import Foundation

/// Fixed reply texts that are not server data.
enum AgentReplyText {
  static let accessOff = "Agent access is off. Turn it on in Holeberry Settings > AI."
  static let actionNotAllowed = "This action is not allowed. Change it in Holeberry Settings > AI."
  static let unknownServer = #"No server has this ID. Run "holeberry servers" to see the IDs."#
  static let noServers = "Holeberry has no servers. Add one in Holeberry Settings."
  static let incompleteSuffix = " Totals are incomplete."
  static let blockingPaused = "Blocking is paused."
  static let blockingResumed = "Blocking is resumed."
  static let gravityUpdateStarted = "Gravity update started."
  static let gravityAlreadyRunning = "A Gravity update is already running."
  static let gravityBusy = "Another Gravity update is running. Try again when it ends."
  static let declined = "The user did not allow this action."
  static let confirmationBusy = "Another request is waiting for the user."
  static let invalidDomain = "This is not a valid domain name."

  static func failure(label: String, error: ServerError) -> String {
    if case .network = error {
      return noResponse(label: label)
    }
    switch ServerCheckFailure.classify(error) {
    case .auth(let reason):
      switch reason {
      case .missingCredential:
        return "\(label) has no saved password or token. Add it in Holeberry Settings."
      case .totpRequired:
        return "\(label) needs an app password, because two-factor sign-in is on."
      case .rateLimited, .sessionLimitReached:
        return "\(label) does not allow a new sign-in now. Try again later."
      case .passwordMayHaveChanged, .authenticationFailed:
        return "\(label) did not accept the saved password or token."
      }
    case .certificateRejected:
      return "\(label) has a certificate that Holeberry does not trust."
    case .unreachable, .unsupported:
      return unusableAnswer(label: label)
    }
  }

  static func noResponse(label: String) -> String {
    "\(label) did not respond."
  }

  static func unusableAnswer(label: String) -> String {
    "\(label) gave an answer that Holeberry cannot use."
  }

  static func hiddenDevices(label: String) -> String {
    "\(label) returned no devices. Pi-hole can be set to hide its devices."
  }

  static func hiddenQueries(label: String) -> String {
    "\(label) returned no queries. Pi-hole can be set to hide its queries."
  }

  static func unblocked(_ domain: String) -> String {
    "Unblocked \(domain)."
  }

  static func alreadyAllowed(_ domain: String) -> String {
    "\(domain) was already allowed."
  }

  static func didNotApply(label: String) -> String {
    "\(label) did not apply the change."
  }

  static func unblockInProgress(label: String, domain: String) -> String {
    "Another unblock of \(domain) is running on \(label)."
  }

  static func disabledAllowlistEntry(label: String, domain: String) -> String {
    "\(label) has a disabled allowlist entry for \(domain), so it is still blocked. Enable it in Pi-hole."
  }

  static func unreadableAllowlistEntry(label: String, domain: String) -> String {
    "\(label) has an allowlist entry for \(domain) that Holeberry cannot read."
  }

  static func doesNotSupport(label: String) -> String {
    "\(label) does not support this action."
  }

  static func publicURLString(_ raw: String) -> String {
    if var components = URLComponents(string: raw), components.host != nil {
      components.user = nil
      components.password = nil
      if let sanitized = components.string {
        return sanitized
      }
    }
    return strippingUserInfo(raw)
  }

  private static func strippingUserInfo(_ raw: String) -> String {
    guard let schemeEnd = raw.range(of: "://") else {
      return raw.contains("@") ? "" : raw
    }
    let afterScheme = raw[schemeEnd.upperBound...]
    let authorityEnd = afterScheme.firstIndex { "/?#".contains($0) } ?? afterScheme.endIndex
    let authority = afterScheme[..<authorityEnd]
    guard let atIndex = authority.lastIndex(of: "@") else {
      return raw
    }
    let host = authority[authority.index(after: atIndex)...]
    let suffix = afterScheme[authorityEnd...]
    return String(raw[..<schemeEnd.upperBound]) + host + suffix
  }
}

extension ServerConfig {
  var agentReplyLabel: String {
    if let label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return label
    }
    if let host = url.hostname {
      return host
    }
    let publicURL = AgentReplyText.publicURLString(url)
    return publicURL.isEmpty ? "Pi-hole" : publicURL
  }
}
