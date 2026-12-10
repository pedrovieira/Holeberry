import HoleberryCore
import SwiftUI
import SymbolPicker

// swiftlint:disable file_length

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
  let mode: ConnectionFormMode
  var serverCount: Int = 0
  let onDismiss: () -> Void
  let onCancel: () -> Void

  let serverLifecycle: any ServerLifecycleManaging
  private let submitter: ConnectionSubmitter

  init(
    mode: ConnectionFormMode,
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
    _iconName = State(initialValue: mode.existingIcon ?? "")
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
    ConnectionFormRules.hasURLError(url: url, isCreating: isCreating)
  }

  private var canCreate: Bool {
    ConnectionFormRules.canSubmit(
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

      VStack(spacing: 8) {
        HStack(spacing: 4) {
          Text("Label")
            .frame(width: 85, alignment: .trailing)
          LimitedTextField(
            text: $label,
            maxLength: ConnectionFormRules.labelMaxLength,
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
          Button(Self.openWebUIButtonTitle) {
            if let nsURL = URL(string: ConnectionFormRules.webUIURL(url)) {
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
    let submittedLabel = ConnectionFormRules.submittedLabel(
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
    case .failure:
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

// MARK: - Copy

extension ConnectionSheet {
  static func sheetTitle(for mode: ConnectionFormMode) -> String {
    switch mode {
    case .add: return String(localized: "New Connection")
    case .edit: return String(localized: "Edit Connection")
    case .reauthenticate: return String(localized: "Re-authenticate")
    }
  }

  static func submitTitle(for mode: ConnectionFormMode) -> String {
    switch mode {
    case .add: return String(localized: "Create")
    case .edit: return String(localized: "Update")
    case .reauthenticate: return String(localized: "Re-authenticate")
    }
  }

  static let openWebUIButtonTitle = String(localized: "Open Pi-hole Web UI")
  static let cancelButtonTitle = String(localized: "Cancel")

  static func failureMessage(
    for outcome: ConnectionSubmitOutcome,
    mode: ConnectionFormMode,
    url: String
  ) -> String? {
    guard case .failure(let failure) = outcome else { return nil }
    switch failure {
    case .timedOut:
      return timeoutMessage(for: mode)
    case .probeTimedOut:
      return "Timed out checking the server certificate (8s)."
    case .totpRequired:
      return "Your Pi-hole uses TOTP. Create an Application Password in the web UI and use it here."
    case .tlsUntrusted:
      return tlsMessage(for: url)
    case .updateFailed:
      return "Update failed. Could not save the server changes. Try again."
    case .failed(let error):
      return failedMessage(for: mode, error: error)
    }
  }

  static func isTOTP(_ outcome: ConnectionSubmitOutcome) -> Bool {
    if case .failure(.totpRequired) = outcome { return true }
    return false
  }

  private static func timeoutMessage(for mode: ConnectionFormMode) -> String? {
    switch mode {
    case .add: return "Creation failed. Timed out (10s)"
    case .edit: return nil
    case .reauthenticate: return "Re-authentication failed. Timed out (10s)"
    }
  }

  private static func tlsMessage(for url: String) -> String {
    if ServerConfig.validatedURL(ServerConfig.normalizedURL(url))?.scheme?.lowercased() == "http" {
      return "This server redirects to HTTPS, and macOS does not trust its certificate. "
        + "Use the server's https:// address instead."
    }
    return "The server certificate changed while adding. Try again."
  }

  private static func failedMessage(for mode: ConnectionFormMode, error: any Error) -> String {
    switch mode {
    case .add: return "Creation failed: \(error.localizedDescription)"
    case .edit: return "Update failed: \(error.localizedDescription)"
    case .reauthenticate: return "Re-authentication failed: \(error.localizedDescription)"
    }
  }
}

// MARK: - Helpers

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
