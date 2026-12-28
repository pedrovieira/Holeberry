import Foundation
import HoleberryCore

/// Why a connection submission failed. Carries no user-facing copy.
enum ConnectionSubmitFailure {
  case timedOut
  case probeTimedOut
  case totpRequired
  case tlsUntrusted(host: String?)
  case updateFailed
  case failed(any Error)
}

/// The result of a connection submission.
enum ConnectionSubmitOutcome {
  case success
  case cancelled
  case failure(ConnectionSubmitFailure)
  /// The probe found a pin the user must confirm before anything is saved.
  case needsCertificateTrust(fingerprint: String)
}

/// Runs the connection form's submit flow against the server lifecycle.
@MainActor
struct ConnectionSubmitter {
  private let serverLifecycle: any ServerLifecycleManaging
  private let sleep: @Sendable (TimeInterval) async throws -> Void

  init(
    serverLifecycle: any ServerLifecycleManaging,
    sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await sleepForSeconds($0) }
  ) {
    self.serverLifecycle = serverLifecycle
    self.sleep = sleep
  }

  // swiftlint:disable:next function_parameter_count
  func submit(
    mode: SheetMode,
    url: String,
    credential: String,
    label: String,
    generatedLabel: String,
    icon: String
  ) async -> ConnectionSubmitOutcome {
    let submittedLabel = ConnectionSheet.submittedLabel(typed: label, generated: generatedLabel)
    switch mode {
    case .add:
      return await add(label: submittedLabel, url: url, credential: credential, icon: icon)
    case .edit(let server, _):
      return await edit(server: server, label: submittedLabel, url: url, credential: credential, icon: icon)
    case .reauthenticate(let server):
      return await reauthenticate(server: server, url: url, credential: credential, label: label, icon: icon)
    }
  }

  /// Finishes an add after the user confirmed the pinned certificate.
  func finishAdd(
    label: String,
    url: String,
    credential: String,
    icon: String,
    fingerprint: String
  ) async -> ConnectionSubmitOutcome {
    await performAdd(
      label: label,
      url: url,
      credential: credential,
      icon: icon,
      trust: .pinned(sha256: fingerprint)
    )
  }

  /// Finishes an edit after the user confirmed the pinned certificate.
  // swiftlint:disable:next function_parameter_count
  func finishEdit(
    server: ServerConfig,
    label: String,
    url: String,
    credential: String,
    icon: String,
    fingerprint: String
  ) async -> ConnectionSubmitOutcome {
    performEdit(
      server: server,
      label: label,
      url: url,
      credential: credential,
      icon: icon,
      trust: .pinned(sha256: fingerprint)
    )
  }

  // MARK: - Add

  private func add(
    label: String,
    url: String,
    credential: String,
    icon: String
  ) async -> ConnectionSubmitOutcome {
    let result = await probeCertificate(for: url)
    guard !Task.isCancelled else { return .cancelled }
    switch result {
    case .failure(let outcome):
      return outcome
    case .trust(let trust):
      return await performAdd(label: label, url: url, credential: credential, icon: icon, trust: trust)
    case .pinned(let fingerprint):
      return .needsCertificateTrust(fingerprint: fingerprint)
    }
  }

  private func performAdd(
    label: String,
    url: String,
    credential: String,
    icon: String,
    trust: ServerTrust?
  ) async -> ConnectionSubmitOutcome {
    guard !Task.isCancelled else { return .cancelled }
    do {
      try await withThrowingTimeout(seconds: 10, sleep: sleep) {
        _ = try await serverLifecycle.addServer(
          label: label,
          icon: ConnectionSheet.icon(icon),
          url: url,
          credential: credential,
          trust: trust
        )
      }
      return .success
    } catch is CancellationError {
      return .cancelled
    } catch is TimeoutError {
      return .failure(.timedOut)
    } catch ServerError.tlsUntrusted(let host) {
      return .failure(.tlsUntrusted(host: host))
    } catch ServerError.totpRequired {
      return .failure(.totpRequired)
    } catch {
      return .failure(.failed(error))
    }
  }

  // MARK: - Edit

  private func edit(
    server: ServerConfig,
    label: String,
    url: String,
    credential: String,
    icon: String
  ) async -> ConnectionSubmitOutcome {
    guard ServerURLUtils.editChangesURL(url, current: server.url) else {
      return performEdit(
        server: server,
        label: label,
        url: url,
        credential: credential,
        icon: icon,
        trust: nil
      )
    }
    let result = await probeCertificate(for: url)
    guard !Task.isCancelled else { return .cancelled }
    switch result {
    case .failure(let outcome):
      return outcome
    case .trust(let trust):
      return performEdit(
        server: server,
        label: label,
        url: url,
        credential: credential,
        icon: icon,
        trust: trust
      )
    case .pinned(let fingerprint):
      return .needsCertificateTrust(fingerprint: fingerprint)
    }
  }

  // swiftlint:disable:next function_parameter_count
  private func performEdit(
    server: ServerConfig,
    label: String,
    url: String,
    credential: String,
    icon: String,
    trust: ServerTrust?
  ) -> ConnectionSubmitOutcome {
    guard !Task.isCancelled else { return .cancelled }
    let updated = serverLifecycle.updateServer(
      id: server.id,
      label: label,
      icon: ConnectionSheet.icon(icon),
      url: url,
      credential: credential.isEmpty ? nil : credential,
      kind: nil,
      trust: trust
    )
    return updated ? .success : .failure(.updateFailed)
  }

  // MARK: - Re-authentication

  private func reauthenticate(
    server: ServerConfig,
    url: String,
    credential: String,
    label: String,
    icon: String
  ) async -> ConnectionSubmitOutcome {
    let isPasswordless: Bool
    do {
      isPasswordless = try await withThrowingTimeout(seconds: 10, sleep: sleep) {
        try await serverLifecycle.verifyCredential(id: server.id, credential: credential)
      }
    } catch is CancellationError {
      return .cancelled
    } catch is TimeoutError {
      return .failure(.timedOut)
    } catch ServerError.totpRequired {
      return .failure(.totpRequired)
    } catch {
      return .failure(.failed(error))
    }

    guard !Task.isCancelled else { return .cancelled }

    let serverLabel = ConnectionSheet.reauthLabel(typed: label, existing: server.label)
    let updated = serverLifecycle.updateServer(
      id: server.id,
      label: serverLabel,
      icon: ConnectionSheet.icon(icon),
      url: url,
      credential: isPasswordless ? "" : credential
    )
    return updated ? .success : .failure(.updateFailed)
  }

  // MARK: - Certificate probe

  private enum ProbeResult {
    case trust(ServerTrust?)
    case pinned(String)
    case failure(ConnectionSubmitOutcome)
  }

  private func probeCertificate(for url: String) async -> ProbeResult {
    do {
      let trust = try await withThrowingTimeout(seconds: 8, sleep: sleep) {
        try await serverLifecycle.checkCertificate(url: url)
      }
      if case .pinned(let sha256) = trust {
        return .pinned(sha256)
      }
      return .trust(trust)
    } catch is CancellationError {
      return .failure(.cancelled)
    } catch is TimeoutError {
      return .failure(.failure(.probeTimedOut))
    } catch {
      return .failure(.failure(.failed(error)))
    }
  }
}
