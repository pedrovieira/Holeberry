import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

@MainActor
@Suite("Connection submitter")
struct ConnectionSubmitterTests {
  private let server = ServerConfig(
    label: "Home",
    icon: "star.fill",
    url: "http://pi.hole",
    version: .v6
  )

  private func makeSubmitter(
    _ mock: MockServerLifecycleManaging,
    sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in await blockUntilCancelled() }
  ) -> ConnectionSubmitter {
    ConnectionSubmitter(serverLifecycle: mock, sleep: sleep)
  }

  private func submit(
    _ submitter: ConnectionSubmitter,
    mode: SheetMode = .add(prefillURL: nil),
    url: String = "http://pi.hole",
    credential: String = "",
    label: String = "",
    generatedLabel: String = "silent-reef",
    icon: String = ""
  ) async -> ConnectionSubmitOutcome {
    await submitter.submit(
      mode: mode,
      url: url,
      credential: credential,
      label: label,
      generatedLabel: generatedLabel,
      icon: icon
    )
  }

  // MARK: - Add

  @Test("add probes, then sends the verbatim URL")
  func addHappyPath() async {
    let mock = MockServerLifecycleManaging()
    let outcome = await submit(makeSubmitter(mock), url: " http://pi.hole/admin ")

    #expect(isSuccess(outcome))
    #expect(mock.checkCertificateCallCount == 1)
    #expect(mock.checkCertificateLastURL == " http://pi.hole/admin ")
    #expect(mock.addServerCallCount == 1)
    #expect(mock.addServerLastArgs?.label == "silent-reef")
    #expect(mock.addServerLastArgs?.icon == nil)
    #expect(mock.addServerLastArgs?.url == " http://pi.hole/admin ")
    #expect(mock.addServerLastArgs?.credential.isEmpty == true)
    #expect(mock.addServerLastArgs?.trust == nil)
    #expect(mock.verifyCredentialCallCount == 0)
    #expect(mock.updateServerCallCount == 0)
  }

  @Test("an add sends a typed credential to the server")
  func addSendsTypedCredential() async {
    let mock = MockServerLifecycleManaging()
    mock.checkCertificateStub = .success(ServerTrust.system)

    let outcome = await submit(
      makeSubmitter(mock),
      url: "https://pi.hole",
      credential: "s3cret-token"
    )

    #expect(isSuccess(outcome))
    #expect(mock.addServerLastArgs?.credential == "s3cret-token")
  }

  @Test("add maps TOTP, other errors and cancellation")
  func addFailureMapping() async {
    let totpMock = MockServerLifecycleManaging()
    totpMock.addServerStub = .failure(ServerError.totpRequired)
    #expect(isTotpRequired(await submit(makeSubmitter(totpMock))))

    let otherMock = MockServerLifecycleManaging()
    otherMock.addServerStub = .failure(ServerError.unauthorized)
    let otherOutcome = await submit(makeSubmitter(otherMock))
    #expect(isFailed(otherOutcome, with: ServerError.unauthorized))

    let cancelMock = MockServerLifecycleManaging()
    cancelMock.addServerStub = .failure(CancellationError())
    #expect(isCancelled(await submit(makeSubmitter(cancelMock))))
  }

  @Test("add asks the sleep for 10 seconds and times out")
  func addTimesOut() async {
    let mock = MockServerLifecycleManaging()
    let gate = CallGate()
    mock.addServerHandler = { _, _, _, _, _ in
      try await gate.waitCancellable()
    }
    let recorder = SleepRecorder()
    let sleep: @Sendable (TimeInterval) async throws -> Void = { seconds in
      let callIndex = await recorder.record(seconds)
      if callIndex == 0 {
        await blockUntilCancelled()
      }
    }

    let outcome = await submit(makeSubmitter(mock, sleep: sleep))

    #expect(isTimedOut(outcome))
    #expect(await recorder.values == [8, 10])
  }

  @Test("the probe trust decision is sent on add")
  func addSendsProbeTrust() async {
    let mock = MockServerLifecycleManaging()
    mock.checkCertificateStub = .success(ServerTrust.system)

    let outcome = await submit(makeSubmitter(mock), url: "https://pi.hole")

    #expect(isSuccess(outcome))
    #expect(mock.checkCertificateLastURL == "https://pi.hole")
    #expect(mock.addServerLastArgs?.url == "https://pi.hole")
    #expect(mock.addServerLastArgs?.trust == .system)
  }

  @Test("a pinned probe prompts, then finishAdd sends the pin")
  func addPinnedProbePrompts() async {
    let mock = MockServerLifecycleManaging()
    mock.checkCertificateStub = .success(ServerTrust.pinned(sha256: "AB"))
    let submitter = makeSubmitter(mock)

    let prompt = await submit(
      submitter,
      url: "https://pi.hole",
      credential: "s3cret-token"
    )

    #expect(trustFingerprint(prompt) == "AB")
    #expect(mock.checkCertificateLastURL == "https://pi.hole")
    #expect(mock.addServerCallCount == 0)

    let outcome = await submitter.finishAdd(
      label: "silent-reef",
      url: "https://pi.hole",
      credential: "s3cret-token",
      icon: "",
      fingerprint: "AB"
    )

    #expect(isSuccess(outcome))
    #expect(mock.addServerCallCount == 1)
    #expect(mock.addServerLastArgs?.url == "https://pi.hole")
    #expect(mock.addServerLastArgs?.credential == "s3cret-token")
    #expect(mock.addServerLastArgs?.trust == .pinned(sha256: "AB"))
  }

  @Test("a probe timeout asks the sleep for 8 seconds and sends no add")
  func probeTimesOut() async {
    let mock = MockServerLifecycleManaging()
    let gate = CallGate()
    mock.checkCertificateHandler = { _ in
      try await gate.waitCancellable()
      return nil
    }
    let recorder = SleepRecorder()

    let outcome = await submit(
      makeSubmitter(mock) { seconds in
        _ = await recorder.record(seconds)
      }
    )

    #expect(isProbeTimedOut(outcome))
    #expect(await recorder.values == [8])
    #expect(mock.addServerCallCount == 0)
  }

  @Test("a probe failure sends no add")
  func probeFailureSendsNoAdd() async {
    let mock = MockServerLifecycleManaging()
    mock.checkCertificateStub = .failure(ServerError.unauthorized)

    let outcome = await submit(makeSubmitter(mock))

    #expect(isFailed(outcome, with: ServerError.unauthorized))
    #expect(mock.addServerCallCount == 0)
  }

  @Test("a TLS failure during add reports tlsUntrusted")
  func addTLSUntrusted() async {
    let mock = MockServerLifecycleManaging()
    mock.checkCertificateStub = .success(ServerTrust.system)
    mock.addServerStub = .failure(ServerError.tlsUntrusted(host: "proxy.home"))

    let outcome = await submit(makeSubmitter(mock))

    #expect(isTLSUntrusted(outcome))
    #expect(tlsHost(outcome) == "proxy.home")
    #expect(mock.addServerCallCount == 1)
  }

  // MARK: - Edit

  @Test("an unchanged edit skips the probe and keeps the credential")
  func editUnchangedKeepsCredential() async {
    let mock = MockServerLifecycleManaging()
    let outcome = await submit(
      makeSubmitter(mock),
      mode: .edit(server),
      url: server.url
    )

    #expect(isSuccess(outcome))
    #expect(mock.checkCertificateCallCount == 0)
    #expect(mock.updateServerCallCount == 1)
    #expect(mock.updateServerLastArgs?.id == server.id)
    #expect(mock.updateServerLastArgs?.credential == nil)
    #expect(mock.updateServerLastArgs?.kind == nil)
    #expect(mock.updateServerLastArgs?.trust == nil)
    #expect(mock.updateServerLastArgs?.url == server.url)
    #expect(mock.verifyCredentialCallCount == 0)
  }

  @Test("an unchanged edit replaces a typed credential")
  func editUnchangedReplacesCredential() async {
    let mock = MockServerLifecycleManaging()
    let outcome = await submit(
      makeSubmitter(mock),
      mode: .edit(server),
      url: server.url,
      credential: "new"
    )

    #expect(isSuccess(outcome))
    #expect(mock.updateServerLastArgs?.credential == "new")
  }

  @Test("an edit that normalizes to the saved URL skips the probe")
  func editNormalizedToSavedURL() async {
    let httpsServer = ServerConfig(label: "Home", url: "https://pi.hole", version: .v6)
    #expect(!ServerURLUtils.editChangesURL("https://pi.hole/admin", current: httpsServer.url))

    let mock = MockServerLifecycleManaging()
    let outcome = await submit(
      makeSubmitter(mock),
      mode: .edit(httpsServer),
      url: "https://pi.hole/admin"
    )

    #expect(isSuccess(outcome))
    #expect(mock.checkCertificateCallCount == 0)
    #expect(mock.updateServerCallCount == 1)
    #expect(mock.updateServerLastArgs?.id == httpsServer.id)
    #expect(mock.updateServerLastArgs?.trust == nil)
  }

  @Test("a changed edit probes and sends the system trust")
  func editChangedSendsSystemTrust() async {
    let mock = MockServerLifecycleManaging()
    mock.checkCertificateStub = .success(ServerTrust.system)

    let outcome = await submit(
      makeSubmitter(mock),
      mode: .edit(server),
      url: "https://10.0.0.5"
    )

    #expect(isSuccess(outcome))
    #expect(mock.checkCertificateCallCount == 1)
    #expect(mock.checkCertificateLastURL == "https://10.0.0.5")
    #expect(mock.updateServerLastArgs?.id == server.id)
    #expect(mock.updateServerLastArgs?.url == "https://10.0.0.5")
    #expect(mock.updateServerLastArgs?.trust == .system)
    #expect(mock.updateServerLastArgs?.kind == nil)
    #expect(mock.verifyCredentialCallCount == 0)
  }

  @Test("a pinned edit probe prompts, then finishEdit sends the pin")
  func editPinnedProbePrompts() async {
    let mock = MockServerLifecycleManaging()
    mock.checkCertificateStub = .success(ServerTrust.pinned(sha256: "AB"))
    let submitter = makeSubmitter(mock)

    let prompt = await submit(
      submitter,
      mode: .edit(server),
      url: "https://10.0.0.5"
    )

    #expect(trustFingerprint(prompt) == "AB")
    #expect(mock.updateServerCallCount == 0)

    let outcome = await submitter.finishEdit(
      server: server,
      label: "Home",
      url: "https://10.0.0.5",
      credential: "",
      icon: "star.fill",
      fingerprint: "AB"
    )

    #expect(isSuccess(outcome))
    #expect(mock.updateServerLastArgs?.id == server.id)
    #expect(mock.updateServerLastArgs?.url == "https://10.0.0.5")
    #expect(mock.updateServerLastArgs?.trust == .pinned(sha256: "AB"))
  }

  @Test("a changed edit probe timeout sends no update")
  func editProbeTimesOut() async {
    let mock = MockServerLifecycleManaging()
    let gate = CallGate()
    mock.checkCertificateHandler = { _ in
      try await gate.waitCancellable()
      return nil
    }
    let recorder = SleepRecorder()

    let outcome = await submit(
      makeSubmitter(mock) { seconds in
        _ = await recorder.record(seconds)
      },
      mode: .edit(server),
      url: "https://10.0.0.5"
    )

    #expect(isProbeTimedOut(outcome))
    #expect(await recorder.values == [8])
    #expect(mock.updateServerCallCount == 0)
  }

  @Test("a changed edit probe failure sends no update")
  func editProbeFailureSendsNoUpdate() async {
    let mock = MockServerLifecycleManaging()
    mock.checkCertificateStub = .failure(ServerError.unauthorized)

    let outcome = await submit(
      makeSubmitter(mock),
      mode: .edit(server),
      url: "https://10.0.0.5"
    )

    #expect(isFailed(outcome, with: ServerError.unauthorized))
    #expect(mock.updateServerCallCount == 0)
  }

  @Test("a refused update reports updateFailed")
  func editUpdateRefused() async {
    let mock = MockServerLifecycleManaging()
    mock.updateServerStub = false

    let outcome = await submit(
      makeSubmitter(mock),
      mode: .edit(server),
      url: server.url
    )

    #expect(isUpdateFailed(outcome))
  }

  // MARK: - Re-authentication

  @Test("re-auth keeps a typed credential when the server has a password")
  func reauthWithPasswordKeepsTypedCredential() async {
    let mock = MockServerLifecycleManaging()
    mock.verifyCredentialStub = .success(false)

    let outcome = await submit(
      makeSubmitter(mock),
      mode: .reauthenticate(server),
      credential: "typed"
    )

    #expect(isSuccess(outcome))
    #expect(mock.verifyCredentialCallCount == 1)
    #expect(mock.verifyCredentialLastArgs?.id == server.id)
    #expect(mock.verifyCredentialLastArgs?.credential == "typed")
    #expect(mock.updateServerLastArgs?.id == server.id)
    #expect(mock.updateServerLastArgs?.credential == "typed")
  }

  @Test("re-auth clears the credential on a password-less server")
  func reauthPasswordlessClearsCredential() async {
    let mock = MockServerLifecycleManaging()
    mock.verifyCredentialStub = .success(true)

    let outcome = await submit(
      makeSubmitter(mock),
      mode: .reauthenticate(server),
      credential: "typed"
    )

    #expect(isSuccess(outcome))
    #expect(mock.verifyCredentialLastArgs?.id == server.id)
    #expect(mock.verifyCredentialLastArgs?.credential == "typed")
    #expect(mock.updateServerLastArgs?.id == server.id)
    #expect(mock.updateServerLastArgs?.credential?.isEmpty == true)
  }

  @Test("re-auth maps TOTP, other errors and cancellation")
  func reauthFailureMapping() async {
    let totpMock = MockServerLifecycleManaging()
    totpMock.verifyCredentialStub = .failure(ServerError.totpRequired)
    #expect(
      isTotpRequired(
        await submit(makeSubmitter(totpMock), mode: .reauthenticate(server), credential: "typed")
      )
    )
    #expect(totpMock.verifyCredentialLastArgs?.id == server.id)
    #expect(totpMock.verifyCredentialLastArgs?.credential == "typed")
    #expect(totpMock.updateServerCallCount == 0)

    let otherMock = MockServerLifecycleManaging()
    otherMock.verifyCredentialStub = .failure(ServerError.unauthorized)
    #expect(
      isFailed(
        await submit(makeSubmitter(otherMock), mode: .reauthenticate(server), credential: "typed"),
        with: ServerError.unauthorized
      )
    )
    #expect(otherMock.verifyCredentialLastArgs?.id == server.id)
    #expect(otherMock.verifyCredentialLastArgs?.credential == "typed")
    #expect(otherMock.updateServerCallCount == 0)

    let cancelMock = MockServerLifecycleManaging()
    cancelMock.verifyCredentialStub = .failure(CancellationError())
    #expect(
      isCancelled(
        await submit(makeSubmitter(cancelMock), mode: .reauthenticate(server), credential: "typed")
      )
    )
    #expect(cancelMock.verifyCredentialLastArgs?.id == server.id)
    #expect(cancelMock.verifyCredentialLastArgs?.credential == "typed")
    #expect(cancelMock.updateServerCallCount == 0)
  }

  @Test("re-auth asks the sleep for 10 seconds and times out")
  func reauthTimesOut() async {
    let mock = MockServerLifecycleManaging()
    let gate = CallGate()
    mock.verifyCredentialHandler = { _, _ in
      try await gate.waitCancellable()
      return false
    }
    let recorder = SleepRecorder()

    let outcome = await submit(
      makeSubmitter(mock) { seconds in
        _ = await recorder.record(seconds)
      },
      mode: .reauthenticate(server),
      credential: "typed"
    )

    #expect(isTimedOut(outcome))
    #expect(await recorder.values == [10])
    #expect(mock.verifyCredentialLastArgs?.id == server.id)
    #expect(mock.verifyCredentialLastArgs?.credential == "typed")
    #expect(mock.updateServerCallCount == 0)
  }

  @Test("cancelling a re-authentication after the timeout saves nothing")
  func reauthCancelledAfterTimeoutSavesNothing() async {
    let mock = MockServerLifecycleManaging()
    let gate = CallGate()
    let verificationStarted = StartSignal()
    let timerFired = StartSignal()
    mock.verifyCredentialHandler = { _, _ in
      await verificationStarted.signal()
      await gate.wait()
      return false
    }
    let sleep: @Sendable (TimeInterval) async throws -> Void = { _ in
      await verificationStarted.wait()
      await timerFired.signal()
    }
    let submitter = makeSubmitter(mock, sleep: sleep)

    let task = Task {
      await submit(submitter, mode: .reauthenticate(server), credential: "typed")
    }
    await timerFired.wait()
    task.cancel()
    gate.releaseAll()

    #expect(isCancelled(await task.value))
    #expect(mock.verifyCredentialCallCount == 1)
    #expect(mock.updateServerCallCount == 0)
  }

  @Test("a deleted server fails the re-auth")
  func reauthDeletedServer() async {
    let mock = MockServerLifecycleManaging()
    mock.verifyCredentialStub = .failure(ServerError.unknown("Server not found"))

    let outcome = await submit(
      makeSubmitter(mock),
      mode: .reauthenticate(server),
      credential: "typed"
    )

    #expect(isFailed(outcome, with: ServerError.unknown("Server not found")))
    #expect(mock.verifyCredentialLastArgs?.id == server.id)
    #expect(mock.verifyCredentialLastArgs?.credential == "typed")
    #expect(mock.updateServerCallCount == 0)
  }

  @Test("a refused update after verify reports updateFailed")
  func reauthUpdateRefused() async {
    let mock = MockServerLifecycleManaging()
    mock.updateServerStub = false

    let outcome = await submit(
      makeSubmitter(mock),
      mode: .reauthenticate(server),
      credential: "typed"
    )

    #expect(isUpdateFailed(outcome))
    #expect(mock.verifyCredentialLastArgs?.id == server.id)
    #expect(mock.verifyCredentialLastArgs?.credential == "typed")
  }

  @Test("re-auth keeps the stored icon")
  func reauthKeepsStoredIcon() async {
    let mock = MockServerLifecycleManaging()
    let mode = SheetMode.reauthenticate(server)

    let outcome = await submit(
      makeSubmitter(mock),
      mode: mode,
      credential: "typed",
      icon: mode.initialIconName
    )

    #expect(isSuccess(outcome))
    #expect(mock.updateServerLastArgs?.icon == "star.fill")
  }

  @Test("re-auth sends a nil icon when the field is cleared")
  func reauthClearedIconSendsNil() async {
    let mock = MockServerLifecycleManaging()

    let outcome = await submit(
      makeSubmitter(mock),
      mode: .reauthenticate(server),
      credential: "typed",
      icon: ""
    )

    #expect(isSuccess(outcome))
    #expect(mock.updateServerLastArgs?.icon == nil)
  }

  // MARK: - Cancelled trust confirmation

  @Test("finishEdit from a cancelled task updates nothing")
  func finishEditCancelledTask() async {
    let mock = MockServerLifecycleManaging()
    let submitter = makeSubmitter(mock)

    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await submitter.finishEdit(
        server: server,
        label: "Home",
        url: "https://10.0.0.5",
        credential: "",
        icon: "star.fill",
        fingerprint: "AB"
      )
    }

    #expect(isCancelled(await task.value))
    #expect(mock.updateServerCallCount == 0)
  }

  @Test("finishAdd from a cancelled task adds nothing")
  func finishAddCancelledTask() async {
    let mock = MockServerLifecycleManaging()
    let submitter = makeSubmitter(mock)

    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await submitter.finishAdd(
        label: "silent-reef",
        url: "https://pi.hole",
        credential: "",
        icon: "",
        fingerprint: "AB"
      )
    }

    #expect(isCancelled(await task.value))
    #expect(mock.addServerCallCount == 0)
  }

  // MARK: - Cancelled certificate probe

  @Test("cancelling an add during the certificate probe adds nothing")
  func addCancelledDuringProbe() async {
    let mock = MockServerLifecycleManaging()
    let gate = CallGate()
    mock.checkCertificateHandler = { _ in
      try await gate.waitCancellable()
      return nil
    }
    let submitter = makeSubmitter(mock)

    let task = Task {
      await submit(submitter, url: "https://pi.hole")
    }
    await waitUntil { gate.waitingCount == 1 }
    task.cancel()
    gate.releaseAll()

    #expect(isCancelled(await task.value))
    #expect(mock.checkCertificateCallCount == 1)
    #expect(mock.addServerCallCount == 0)
  }

  @Test("cancelling a URL edit during the certificate probe updates nothing")
  func editCancelledDuringProbe() async {
    let mock = MockServerLifecycleManaging()
    let gate = CallGate()
    mock.checkCertificateHandler = { _ in
      try await gate.waitCancellable()
      return nil
    }
    let submitter = makeSubmitter(mock)

    let task = Task {
      await submit(submitter, mode: .edit(server), url: "https://10.0.0.5")
    }
    await waitUntil { gate.waitingCount == 1 }
    task.cancel()
    gate.releaseAll()

    #expect(isCancelled(await task.value))
    #expect(mock.checkCertificateCallCount == 1)
    #expect(mock.updateServerCallCount == 0)
  }
}

private func blockUntilCancelled() async {
  let (stream, continuation) = AsyncStream<Void>.makeStream()
  defer { continuation.finish() }
  for await _ in stream {}
}

private actor SleepRecorder {
  private(set) var values: [TimeInterval] = []

  func record(_ seconds: TimeInterval) -> Int {
    values.append(seconds)
    return values.count - 1
  }
}

private actor StartSignal {
  private var started = false
  private var waiter: CheckedContinuation<Void, Never>?

  func signal() {
    started = true
    waiter?.resume()
    waiter = nil
  }

  func wait() async {
    if started { return }
    await withCheckedContinuation { continuation in
      waiter = continuation
    }
  }
}

private func isSuccess(_ outcome: ConnectionSubmitOutcome) -> Bool {
  if case .success = outcome { return true }
  return false
}

private func isCancelled(_ outcome: ConnectionSubmitOutcome) -> Bool {
  if case .cancelled = outcome { return true }
  return false
}

private func isTimedOut(_ outcome: ConnectionSubmitOutcome) -> Bool {
  if case .failure(.timedOut) = outcome { return true }
  return false
}

private func isProbeTimedOut(_ outcome: ConnectionSubmitOutcome) -> Bool {
  if case .failure(.probeTimedOut) = outcome { return true }
  return false
}

private func isTotpRequired(_ outcome: ConnectionSubmitOutcome) -> Bool {
  if case .failure(.totpRequired) = outcome { return true }
  return false
}

private func isUpdateFailed(_ outcome: ConnectionSubmitOutcome) -> Bool {
  if case .failure(.updateFailed) = outcome { return true }
  return false
}

private func isTLSUntrusted(_ outcome: ConnectionSubmitOutcome) -> Bool {
  if case .failure(.tlsUntrusted) = outcome { return true }
  return false
}

private func tlsHost(_ outcome: ConnectionSubmitOutcome) -> String? {
  guard case .failure(.tlsUntrusted(let host)) = outcome else { return nil }
  return host
}

private func isFailed(_ outcome: ConnectionSubmitOutcome, with expected: ServerError) -> Bool {
  guard case .failure(.failed(let error)) = outcome else { return false }
  return error as? ServerError == expected
}

private func trustFingerprint(_ outcome: ConnectionSubmitOutcome) -> String? {
  guard case .needsCertificateTrust(let fingerprint) = outcome else { return nil }
  return fingerprint
}
