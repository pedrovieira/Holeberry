import HoleberryCore
import OSLog
import SwiftUI
import SymbolPicker

// swiftlint:disable file_length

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
    switch self {
    case .edit(let config, _): return config.icon
    case .reauthenticate(let config): return config.icon
    case .add: return nil
    }
  }

  /// The icon field's starting value: the saved icon, or empty.
  var initialIconName: String { existingIcon ?? "" }

  /// Whether the form treats the server as having a stored credential.
  ///
  /// Add and re-auth always enable the field. Edit asks `read` for the edited
  /// server, and a missing credential means the server is password-less.
  func hasStoredCredential(using read: (UUID) -> Bool) -> Bool {
    guard let editingServer else { return true }
    return read(editingServer.id)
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
  private let submitter: ConnectionSubmitter
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "connection-sheet")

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
    submitter = ConnectionSubmitter(serverLifecycle: serverLifecycle)
    _label = State(initialValue: mode.existingLabel ?? "")
    _iconName = State(initialValue: mode.initialIconName)
    hasStoredCredential = mode.hasStoredCredential { id in
      serverLifecycle.hasStoredCredential(id: id)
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

  private var hasURLError: Bool {
    Self.hasURLError(url: url, isCreating: isCreating)
  }

  private var canCreate: Bool {
    Self.canSubmit(
      mode: mode,
      url: url,
      credential: credential,
      label: label,
      icon: iconName,
      isCreating: isCreating
    )
  }

  var body: some View {
    VStack(spacing: 12) {
      Text(Self.sheetTitle(for: mode))
        .font(.headline)

      Divider()

      iconCircleView

      Grid(horizontalSpacing: 4, verticalSpacing: 8) {
        GridRow {
          Text("Label")
            .gridColumnAlignment(.trailing)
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

        GridRow {
          Text("URL")
            .gridColumnAlignment(.trailing)
          TextField("", text: $url, prompt: Text(verbatim: "http://192.168.1.2"))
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

        GridRow {
          Text("Credential")
            .gridColumnAlignment(.trailing)
          HStack(spacing: 4) {
            SecureField(hasStoredCredential ? "" : "No password saved", text: $credential)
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
          Button(Self.openWebUIButtonTitle) {
            if let nsURL = URL(string: Self.webUIURL(url)) {
              NSWorkspace.shared.open(nsURL)
            }
          }
          Button(Self.cancelButtonTitle, action: handleCancel)
            .font(.system(size: 12))
        } else {
          Spacer()
          Button(Self.cancelButtonTitle, action: handleCancel)
            .font(.system(size: 12))
          Button {
            startSubmit()
          } label: {
            Text(Self.submitTitle(for: mode))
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
        submitTask = Task { await confirm(pending) }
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

  private func submit() async {
    isCreating = true
    createError = nil
    let submittedLabel = Self.submittedLabel(
      typed: label,
      generated: generatedLabel
    )
    let outcome = await submitter.submit(
      mode: mode,
      url: url,
      credential: credential,
      label: label,
      generatedLabel: generatedLabel,
      icon: iconName
    )
    handle(outcome, submittedLabel: submittedLabel)
  }

  private func handle(_ outcome: ConnectionSubmitOutcome, submittedLabel: String) {
    switch outcome {
    case .success:
      onDismiss()
    case .cancelled:
      isCreating = false
    case .failure(let failure):
      if case .failed(let error) = failure {
        logger.error(
          "Connection failed: \(ServerError.logDescription(for: error), privacy: .public)"
        )
      }
      createError = Self.failureMessage(for: outcome, mode: mode, url: url)
      if Self.isTOTP(outcome) {
        isTotpError = true
      }
      triggerShake()
      isCreating = false
    case .needsCertificateTrust(let fingerprint):
      switch mode {
      case .add:
        pendingConfirmation = .add(label: submittedLabel, url: url, fingerprint: fingerprint)
      case .edit(let server, _):
        pendingConfirmation = .edit(
          server: server,
          label: submittedLabel,
          url: url,
          fingerprint: fingerprint
        )
      case .reauthenticate:
        isCreating = false
        return
      }
      isShowingTrustPrompt = true
    }
  }

  private func confirm(_ pending: PendingConfirmation) async {
    pendingConfirmation = nil
    let label: String
    let outcome: ConnectionSubmitOutcome
    switch pending {
    case .add(let pendingLabel, let url, let fingerprint):
      label = pendingLabel
      outcome = await submitter.finishAdd(
        label: pendingLabel,
        url: url,
        credential: credential,
        icon: iconName,
        fingerprint: fingerprint
      )
    case .edit(let server, let pendingLabel, let url, let fingerprint):
      label = pendingLabel
      outcome = await submitter.finishEdit(
        server: server,
        label: pendingLabel,
        url: url,
        credential: credential,
        icon: iconName,
        fingerprint: fingerprint
      )
    }
    handle(outcome, submittedLabel: label)
  }

  private func trustPromptMessage(for pending: PendingConfirmation) -> String {
    let fingerprint: String
    switch pending {
    case .add(_, _, let sha256), .edit(_, _, _, let sha256):
      fingerprint = sha256
    }
    return ServerTrust.firstTrustPromptMessage(fingerprint: fingerprint)
  }
}

// MARK: - Form Rules

extension ConnectionSheet {
  /// Hard cap for the instance label.
  nonisolated static let labelMaxLength = 20

  nonisolated static func isValidURL(_ string: String) -> Bool {
    ServerConfig.validatedURL(ServerConfig.normalizedURL(string)) != nil
  }

  nonisolated static func hasURLError(url: String, isCreating: Bool) -> Bool {
    !isCreating && !url.isEmpty && !isValidURL(url)
  }

  // swiftlint:disable:next function_parameter_count
  nonisolated static func canSubmit(
    mode: SheetMode,
    url: String,
    credential: String,
    label: String,
    icon: String,
    isCreating: Bool
  ) -> Bool {
    let trimmedURL = url.trimmingCharacters(in: .whitespaces)
    let baseValid = !trimmedURL.isEmpty && isValidURL(url) && !isCreating

    switch mode {
    case .add, .reauthenticate:
      // Empty credential = password-less; validated on connect.
      return baseValid
    case .edit:
      let labelChanged = label != (mode.existingLabel ?? "")
      let iconChanged = icon != (mode.existingIcon ?? "")
      let savedURL = mode.editingServer?.url ?? mode.prefillURL
      let urlChanged = url.trimmingCharacters(in: .whitespacesAndNewlines) != savedURL
      return baseValid && (labelChanged || iconChanged || urlChanged || !credential.isEmpty)
    }
  }

  /// The label sent on add or edit: a blank field uses the generated label.
  nonisolated static func submittedLabel(typed: String, generated: String) -> String {
    let isLabelEmpty = typed.trimmingCharacters(in: .whitespaces).isEmpty
    return String((isLabelEmpty ? generated : typed).prefix(labelMaxLength))
  }

  /// The label sent on re-auth. A nil existing label stays nil.
  nonisolated static func reauthLabel(typed: String, existing: String?) -> String? {
    if typed.isEmpty {
      return existing.map { String($0.prefix(labelMaxLength)) }
    }
    return String(typed.prefix(labelMaxLength))
  }

  /// The icon name to save; an empty field means no icon.
  nonisolated static func icon(_ name: String) -> String? {
    name.isEmpty ? nil : name
  }

  /// The Pi-hole web UI URL for a server base URL.
  nonisolated static func webUIURL(_ url: String) -> String {
    ServerConfig.normalizedURL(url) + "/admin"
  }
}

// MARK: - Copy

extension ConnectionSheet {
  static func sheetTitle(for mode: SheetMode) -> String {
    switch mode {
    case .add: return String(localized: "Add Server")
    case .edit: return String(localized: "Edit Server")
    case .reauthenticate: return String(localized: "Sign In Again")
    }
  }

  static func submitTitle(for mode: SheetMode) -> String {
    switch mode {
    case .add: return String(localized: "Add")
    case .edit: return String(localized: "Save")
    case .reauthenticate: return String(localized: "Sign In")
    }
  }

  static let openWebUIButtonTitle = String(localized: "Open Pi-hole Web UI")
  static let cancelButtonTitle = String(localized: "Cancel")

  static func failureMessage(
    for outcome: ConnectionSubmitOutcome,
    mode: SheetMode,
    url: String
  ) -> String? {
    guard case .failure(let failure) = outcome else { return nil }
    switch failure {
    case .timedOut:
      return timeoutMessage(for: mode)
    case .probeTimedOut:
      return "The server didn't respond. Check the address and try again."
    case .totpRequired:
      return "This Pi-hole uses two-factor authentication. Create an app password in its web interface "
        + "and enter it here."
    case .tlsUntrusted(let host):
      return tlsMessage(for: url, host: host)
    case .updateFailed:
      return "Couldn't save your changes. Try again."
    case .failed(let error):
      return error.localizedDescription
    }
  }

  static func isTOTP(_ outcome: ConnectionSubmitOutcome) -> Bool {
    if case .failure(.totpRequired) = outcome { return true }
    return false
  }

  private static func timeoutMessage(for mode: SheetMode) -> String? {
    switch mode {
    case .add: return "The server didn't respond. Check the address and try again."
    case .edit: return nil
    case .reauthenticate: return "The server didn't respond. Try again."
    }
  }

  private static func tlsMessage(for url: String, host: String?) -> String {
    if let redirectHost = ServerURLUtils.differentHost(host, from: url) {
      return "This address redirects to \(redirectHost), whose certificate isn't trusted."
    }
    if ServerConfig.validatedURL(ServerConfig.normalizedURL(url))?.scheme?.lowercased() == "http" {
      return "This server requires HTTPS. Enter its https:// address."
    }
    return "The server certificate changed while adding. Try again."
  }
}

// MARK: - Helpers

struct TimeoutError: Error, LocalizedError {
  var errorDescription: String? { "Timed out" }
}

private enum TimeoutOutcome<T: Sendable>: Sendable {
  case value(T)
  case timedOut
}

/// Runs `operation` with a deadline. A late success wins over the timeout, so an operation that
/// finishes after its deadline (for example a server that is already saved) is not reported as a failure.
/// A caller that is cancelled before the late result arrives gets `CancellationError`, not a late value.
func withThrowingTimeout<T: Sendable>(
  seconds: TimeInterval,
  sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await sleepForSeconds($0) },
  operation: @escaping @MainActor @Sendable () async throws -> T
) async throws -> T {
  try await withThrowingTaskGroup(of: TimeoutOutcome<T>.self) { group in
    group.addTask {
      .value(try await operation())
    }
    group.addTask {
      try await sleep(seconds)
      return .timedOut
    }
    guard let first = try await group.next() else {
      throw TimeoutError()
    }
    switch first {
    case .value(let result):
      group.cancelAll()
      return result
    case .timedOut:
      group.cancelAll()
      guard let late = try? await group.next(), case .value(let result) = late else {
        throw TimeoutError()
      }
      try Task.checkCancellation()
      return result
    }
  }
}

struct CredentialInfoPopover: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Which Credential to Use")
        .font(.system(size: 12, weight: .semibold))

      Group {
        Text("Pi-hole v6:")
          .font(.system(size: 11, weight: .semibold))
        Text("Your web interface password, or an app password from Settings → API → App password.")
          .font(.system(size: 10))
          .foregroundColor(.secondary)

        Text("Pi-hole v5:")
          .font(.system(size: 11, weight: .semibold))
        Text("Your API token from Settings → API → Show API token.")
          .font(.system(size: 10))
          .foregroundColor(.secondary)

        Text("No password set?")
          .font(.system(size: 11, weight: .semibold))
        Text("Leave the field empty.")
          .font(.system(size: 10))
          .foregroundColor(.secondary)
      }
    }
    .padding(12)
    .frame(width: 240)
  }
}
