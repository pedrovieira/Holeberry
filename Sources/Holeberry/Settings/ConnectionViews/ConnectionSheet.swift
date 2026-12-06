import HoleberryCore
import SwiftUI
import SymbolPicker

// swiftlint:disable file_length type_body_length

// MARK: - Sheet Mode

enum SheetMode: Identifiable, Equatable {
  case add(prefillURL: String? = nil)
  case edit(ServerConfig, prefillURL: String? = nil)
  case reauthenticate(ServerConfig)

  var id: String {
    switch self {
    case .add: return "add"
    case .edit: return "edit"
    case .reauthenticate: return "reauthenticate"
    }
  }

  var prefillURL: String {
    switch self {
    case .add(let prefill): return prefill ?? ""
    case .edit(let config, let prefill): return prefill ?? config.url
    case .reauthenticate(let config): return config.url
    }
  }

  /// The server being edited, whose stored URL decides whether a save is a
  /// URL change.
  var editingServer: ServerConfig? {
    if case .edit(let config, _) = self { return config }
    return nil
  }

  var existingLabel: String? {
    switch self {
    case .edit(let config, _): return config.label
    case .reauthenticate(let config): return config.label
    case .add: return nil
    }
  }

  var existingIcon: String? {
    if case .edit(let config, _) = self { return config.icon }
    return nil
  }
}

public struct ShakeEffect: GeometryEffect {
  private let amount: CGFloat = 10.0
  private let shakesPerUnit: CGFloat = 3.0
  public var animatableData: CGFloat
  public init(animatableData: CGFloat) {
    self.animatableData = animatableData
  }

  public func effectValue(size: CGSize) -> ProjectionTransform {
    ProjectionTransform(
      CGAffineTransform(
        translationX: self.amount * sin(self.animatableData * .pi * self.shakesPerUnit),
        y: 0.0
      )
    )
  }
}

// MARK: - Connection Sheet

struct ConnectionSheet: View {
  let mode: SheetMode
  var serverCount: Int = 0
  let onDismiss: () -> Void
  let onCancel: () -> Void

  let serverLifecycle: any ServerLifecycleManaging

  init(
    mode: SheetMode,
    serverCount: Int = 0,
    onDismiss: @escaping () -> Void,
    onCancel: @escaping () -> Void,
    serverLifecycle: any ServerLifecycleManaging
  ) {
    self.mode = mode
    self.serverCount = serverCount
    self.onDismiss = onDismiss
    self.onCancel = onCancel
    self.serverLifecycle = serverLifecycle
    _label = State(initialValue: mode.existingLabel ?? "")
    _iconName = State(initialValue: mode.existingIcon ?? "")
    if case .edit(let config, _) = mode {
      // No stored credential = password-less.
      hasStoredCredential = serverLifecycle.hasStoredCredential(id: config.id)
    } else {
      hasStoredCredential = true
    }
  }

  @State private var label: String = ""
  @State private var generatedLabel: String = ""
  @State private var url: String = ""
  @State private var credential: String = ""
  /// Whether the server has a stored credential (edit mode).
  private let hasStoredCredential: Bool
  @State private var isCreating = false
  @State private var submitTask: Task<Void, Never>?
  @State private var createError: String?
  @State private var showingCredentialInfo = false
  @State private var isTotpError = false
  @State private var shakeTrigger: CGFloat = 0
  @State private var iconName: String = ""
  @State private var showingIconPicker = false
  @State private var pendingConfirmation: PendingConfirmation?
  @State private var isShowingTrustPrompt = false
  @FocusState private var credentialFocused: Bool

  /// The operation waiting for the user to confirm a self-signed fingerprint.
  private enum PendingConfirmation {
    case add(label: String, url: String, fingerprint: String)
    case edit(server: ServerConfig, label: String, url: String, fingerprint: String)
  }

  private enum CertificateProbeResult {
    case trust(ServerTrust?)
    case pinned(String)
    case failed
  }

  /// Hard cap for the instance label; enforced live by `LimitedTextField` and
  /// defensively at save time.
  private static let labelMaxLength = 20

  private var hasURLError: Bool {
    !isCreating && !url.isEmpty && !isValidURL
  }

  private var isValidURL: Bool {
    ServerConfig.validatedURL(ServerConfig.normalizedURL(url)) != nil
  }

  private var canCreate: Bool {
    let trimmedURL = url.trimmingCharacters(in: .whitespaces)
    let baseValid = !trimmedURL.isEmpty && isValidURL && !isCreating
    if isReauthenticate || isAdd {
      // Empty credential = password-less; validated on connect.
      return baseValid
    }
    // Edit mode: require some change.
    let labelChanged = label != (mode.existingLabel ?? "")
    let iconChanged = iconName != (mode.existingIcon ?? "")
    let savedURL = mode.editingServer?.url ?? mode.prefillURL
    let urlChanged = url.trimmingCharacters(in: .whitespacesAndNewlines) != savedURL
    return baseValid && (labelChanged || iconChanged || urlChanged || !credential.isEmpty)
  }

  var body: some View {
    VStack(spacing: 12) {
      Text(isAdd ? "New Connection" : (isReauthenticate ? "Re-authenticate" : "Edit Connection"))
        .font(.headline)

      Divider()

      iconCircleView

      VStack(spacing: 8) {
        HStack(spacing: 4) {
          Text("Label")
            .frame(width: 85, alignment: .trailing)
          LimitedTextField(
            text: $label,
            maxLength: Self.labelMaxLength,
            placeholder: generatedLabel,
            isEnabled: !isCreating
          ) {
            guard canCreate else { return }
            startSubmit()
          }
          .frame(maxWidth: .infinity)
        }

        HStack(spacing: 4) {
          Text("Instance URL")
            .frame(width: 85, alignment: .trailing)
          TextField("", text: $url)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.leading)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .autocorrectionDisabled()
            .textContentType(.URL)
            .disabled(isCreating || isReauthenticate)
            .background(
              RoundedRectangle(cornerRadius: 5)
                .stroke(hasURLError ? Color.red : .clear, lineWidth: 1)
            )
            .onChange(of: url) {
              if isTotpError {
                isTotpError = false
                createError = nil
              }
            }
        }

        HStack(spacing: 4) {
          Text("Credential")
            .frame(width: 85, alignment: .trailing)
          SecureField(hasStoredCredential ? "" : "No password required", text: $credential)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.leading)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .textContentType(.password)
            .disabled(isCreating || !hasStoredCredential)
            .focused($credentialFocused)
            .onChange(of: credential) {
              if isTotpError {
                isTotpError = false
                createError = nil
              }
            }

          Button {
            showingCredentialInfo.toggle()
          } label: {
            Image(systemName: "info.circle")
              .font(.system(size: 14))
              .foregroundColor(.secondary)
          }
          .buttonStyle(.plain)
          .popover(isPresented: $showingCredentialInfo) {
            CredentialInfoPopover()
          }
        }
      }

      if let error = createError {
        VStack(spacing: 4) {
          Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: 10))
            .foregroundColor(.red)
          Text(error)
            .font(.system(size: 11))
            .foregroundColor(.red)
            .multilineTextAlignment(.center)
            .lineLimit(2)
        }
        .frame(maxWidth: .infinity)
      }
      Divider()

      HStack(spacing: 8) {
        if isTotpError {
          Spacer()
          Button("Open Pi-hole Web UI") {
            let webURL = ServerConfig.normalizedURL(url)
            if let nsURL = URL(string: webURL + "/admin") {
              NSWorkspace.shared.open(nsURL)
            }
          }
          Button("Cancel", action: handleCancel)
            .font(.system(size: 12))
        } else {
          Spacer()
          Button("Cancel", action: handleCancel)
            .font(.system(size: 12))
          Button {
            startSubmit()
          } label: {
            Text(isReauthenticate ? "Re-authenticate" : (isAdd ? "Create" : "Update"))
              .opacity(isCreating ? 0 : 1)
              .overlay {
                if isCreating {
                  ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.8)
                }
              }
          }
          .buttonStyle(.borderedProminent)
          .font(.system(size: 12))
          .disabled(!canCreate)
        }
      }
    }
    .padding(20)
    .frame(width: 420)
    .modifier(ShakeEffect(animatableData: shakeTrigger))
    .onSubmit {
      guard canCreate else { return }
      startSubmit()
    }
    .onAppear {
      url = mode.prefillURL
      generatedLabel = isAdd ? WordLabel.generate() : (mode.existingLabel ?? "")
      if isReauthenticate {
        credentialFocused = true
      }
    }
    .alert(
      "Trust This Certificate?",
      isPresented: $isShowingTrustPrompt,
      presenting: pendingConfirmation
    ) { pending in
      Button("Trust") {
        Task { await confirm(pending) }
      }
      Button("Cancel", role: .cancel) {
        pendingConfirmation = nil
        isCreating = false
      }
    } message: { pending in
      Text(trustPromptMessage(for: pending))
    }
  }

  private var iconCircleView: some View {
    ZStack {
      Button {
        showingIconPicker = true
      } label: {
        ZStack {
          if iconName.isEmpty {
            Color.clear
              .frame(width: 48, height: 48)

            Circle()
              .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
              .foregroundColor(.secondary.opacity(0.4))
              .frame(width: 48, height: 48)

            Image(systemName: "plus")
              .font(.system(size: 16, weight: .medium))
              .foregroundColor(.secondary.opacity(0.6))
          } else {
            Color.clear
              .frame(width: 48, height: 48)

            Circle()
              .fill(Color.accentColor.opacity(0.15))
              .frame(width: 48, height: 48)

            Image(systemName: iconName)
              .font(.system(size: 22))
              .foregroundColor(.accentColor)
          }
        }
        .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .disabled(isCreating)
      .popover(isPresented: $showingIconPicker) {
        SymbolPicker(symbolName: $iconName)
          .symbolPickerSymbolsStyle(.filled)
          .symbolPickerDismiss(type: .onSymbolSelect) {
            showingIconPicker = false
          }
          .frame(width: 310, height: 430)
      }

      if !iconName.isEmpty {
        Button {
          iconName = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 14))
            .foregroundColor(.secondary)
            .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
        }
        .buttonStyle(.plain)
        .disabled(isCreating)
        .offset(x: 20, y: -20)
      }
    }
    .padding(.vertical, 4)
  }

  private func triggerShake() {
    withAnimation(.easeOut(duration: 0.45)) {
      shakeTrigger += 1
    }
  }

  private var isAdd: Bool {
    if case .add = mode { return true }
    return false
  }

  private var isReauthenticate: Bool {
    if case .reauthenticate = mode { return true }
    return false
  }

  private func startSubmit() {
    submitTask = Task { await submit() }
  }

  private func handleCancel() {
    submitTask?.cancel()
    isCreating = false
    createError = nil
    onCancel()
  }

  private func submitReauthentication(server: ServerConfig, serverURL: String) async {
    let serverID = server.id
    do {
      let isPasswordless = try await withThrowingTimeout(seconds: 10) {
        try await serverLifecycle.verifyCredential(id: serverID, credential: credential)
      }
      let serverLabel =
        label.isEmpty
        ? server.label.map { String($0.prefix(Self.labelMaxLength)) }
        : String(label.prefix(Self.labelMaxLength))
      let updated = serverLifecycle.updateServer(
        id: server.id,
        label: serverLabel,
        icon: iconName.isEmpty ? nil : iconName,
        url: serverURL,
        // Password-less server discards any typed credential.
        credential: isPasswordless ? "" : credential
      )
      finishUpdate(updated)
    } catch is CancellationError {
      isCreating = false
    } catch _ as TimeoutError {
      createError = "Re-authentication failed. Timed out (10s)"
      triggerShake()
      isCreating = false
    } catch ServerError.totpRequired {
      createError = "Your Pi-hole uses TOTP. Create an Application Password in the web UI and use it here."
      isTotpError = true
      triggerShake()
      isCreating = false
    } catch {
      createError = "Re-authentication failed: \(error.localizedDescription)"
      triggerShake()
      isCreating = false
    }
  }

  private func submit() async {
    isCreating = true
    createError = nil

    // Core normalizes add and changed-update URLs; pass the field verbatim so an
    // untouched legacy URL is preserved.
    let serverURL = url
    let isLabelEmpty = label.trimmingCharacters(in: .whitespaces).isEmpty
    let trimmedLabel = String((isLabelEmpty ? generatedLabel : label).prefix(Self.labelMaxLength))

    if isReauthenticate {
      guard case .reauthenticate(let server) = mode else { return }
      await submitReauthentication(server: server, serverURL: serverURL)
      return
    }

    if isAdd {
      await submitAdd(label: trimmedLabel, serverURL: serverURL)
      return
    }

    guard case .edit(let server, _) = mode else { return }
    if ServerConfig.editChangesURL(serverURL, current: server.url) {
      await submitEditWithProbe(server: server, label: trimmedLabel, serverURL: serverURL)
    } else {
      await performEdit(server: server, label: trimmedLabel, url: serverURL, trust: nil)
    }
  }

  // MARK: - Add

  private func submitAdd(label: String, serverURL: String) async {
    let result = await probeCertificate(for: serverURL, failurePrefix: "Creation failed")
    guard !Task.isCancelled else {
      isCreating = false
      return
    }
    switch result {
    case .failed:
      return
    case .trust(let trust):
      await performAdd(label: label, url: serverURL, trust: trust)
    case .pinned(let sha256):
      pendingConfirmation = .add(label: label, url: serverURL, fingerprint: sha256)
      isShowingTrustPrompt = true
    }
  }

  private func performAdd(label: String, url: String, trust: ServerTrust?) async {
    guard !Task.isCancelled else {
      isCreating = false
      return
    }
    do {
      try await withThrowingTimeout(seconds: 10) {
        _ = try await serverLifecycle.addServer(
          label: label,
          icon: iconName.isEmpty ? nil : iconName,
          url: url,
          credential: credential,
          trust: trust
        )
      }
      onDismiss()
    } catch is CancellationError {
      isCreating = false
    } catch _ as TimeoutError {
      createError = "Creation failed. Timed out (10s)"
      triggerShake()
      isCreating = false
    } catch ServerError.tlsUntrusted {
      createError = "The server certificate changed while adding. Try again."
      triggerShake()
      isCreating = false
    } catch ServerError.totpRequired {
      createError = "Your Pi-hole uses TOTP. Create an Application Password in the web UI and use it here."
      isTotpError = true
      triggerShake()
      isCreating = false
    } catch {
      createError = "Creation failed: \(error.localizedDescription)"
      triggerShake()
      isCreating = false
    }
  }

  // MARK: - Edit

  private func submitEditWithProbe(server: ServerConfig, label: String, serverURL: String) async {
    let result = await probeCertificate(for: serverURL, failurePrefix: "Update failed")
    guard !Task.isCancelled else {
      isCreating = false
      return
    }
    switch result {
    case .failed:
      return
    case .trust(let trust):
      await performEdit(server: server, label: label, url: serverURL, trust: trust)
    case .pinned(let sha256):
      pendingConfirmation = .edit(
        server: server,
        label: label,
        url: serverURL,
        fingerprint: sha256
      )
      isShowingTrustPrompt = true
    }
  }

  private func performEdit(server: ServerConfig, label: String, url: String, trust: ServerTrust?) async {
    guard !Task.isCancelled else {
      isCreating = false
      return
    }
    let updated = serverLifecycle.updateServer(
      id: server.id,
      label: label,
      icon: iconName.isEmpty ? nil : iconName,
      url: url,
      // nil = keep stored credential; a typed value replaces it.
      credential: credential.isEmpty ? nil : credential,
      version: nil,
      trust: trust
    )
    finishUpdate(updated)
  }

  // MARK: - Certificate confirmation

  private func probeCertificate(for url: String, failurePrefix: String) async -> CertificateProbeResult {
    do {
      let trust = try await withThrowingTimeout(seconds: 8) {
        try await serverLifecycle.checkCertificate(url: url)
      }
      if case .pinned(let sha256) = trust {
        return .pinned(sha256)
      }
      return .trust(trust)
    } catch is CancellationError {
      isCreating = false
      return .failed
    } catch _ as TimeoutError {
      createError = "Timed out checking the server certificate (8s)."
      triggerShake()
      isCreating = false
      return .failed
    } catch {
      createError = "\(failurePrefix): \(error.localizedDescription)"
      triggerShake()
      isCreating = false
      return .failed
    }
  }

  private func confirm(_ pending: PendingConfirmation) async {
    pendingConfirmation = nil
    switch pending {
    case .add(let label, let url, let fingerprint):
      await performAdd(label: label, url: url, trust: .pinned(sha256: fingerprint))
    case .edit(let server, let label, let url, let fingerprint):
      await performEdit(server: server, label: label, url: url, trust: .pinned(sha256: fingerprint))
    }
  }

  private func trustPromptMessage(for pending: PendingConfirmation) -> String {
    let fingerprint: String
    switch pending {
    case .add(_, _, let sha256), .edit(_, _, _, let sha256):
      fingerprint = sha256
    }
    return ServerTrust.firstTrustPromptMessage(fingerprint: fingerprint)
  }

  private func finishUpdate(_ succeeded: Bool) {
    if succeeded {
      onDismiss()
    } else {
      createError = "Update failed. Could not save the server changes. Try again."
      triggerShake()
      isCreating = false
    }
  }
}

// MARK: - Trust prompt copy

extension ServerTrust {
  /// The first-trust prompt shared by the connection sheet and the connection list.
  static func firstTrustPromptMessage(fingerprint: String) -> String {
    String(
      localized: """
        This server uses a self-signed certificate. Check that this SHA-256 fingerprint \
        matches the certificate on your Pi-hole:

        \(ServerTrust.formattedFingerprint(fingerprint))
        """
    )
  }
}

// MARK: - Helpers (moved from ConnectionFormView)

struct TimeoutError: Error, LocalizedError {
  var errorDescription: String? { "Timed out" }
}

func withThrowingTimeout<T: Sendable>(
  seconds: TimeInterval,
  operation: @escaping @MainActor @Sendable () async throws -> T
) async throws -> T {
  try await withThrowingTaskGroup(of: T.self) { group in
    group.addTask {
      try await operation()
    }
    group.addTask {
      try await sleepForSeconds(seconds)
      throw TimeoutError()
    }
    guard let result = try await group.next() else {
      throw TimeoutError()
    }
    group.cancelAll()
    return result
  }
}

struct CredentialInfoPopover: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Credential Information")
        .font(.system(size: 12, weight: .semibold))

      Group {
        Text("Pi-hole v6:")
          .font(.system(size: 11, weight: .semibold))
        Text("Use your web interface password, or create an app password in Pi-hole Settings → API → App password.")
          .font(.system(size: 10))
          .foregroundColor(.secondary)

        Text("Pi-hole v5:")
          .font(.system(size: 11, weight: .semibold))
        Text("Use your API token from Pi-hole Admin Console → Settings → API → Show API token.")
          .font(.system(size: 10))
          .foregroundColor(.secondary)

        Text("No password set?")
          .font(.system(size: 11, weight: .semibold))
        Text("Leave the credential field empty. Password-less v6 and v5 instances are fully supported.")
          .font(.system(size: 10))
          .foregroundColor(.secondary)
      }
    }
    .padding(12)
    .frame(width: 240)
  }
}
