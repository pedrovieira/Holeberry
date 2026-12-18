import HoleberryCore
import SwiftUI

// swiftlint:disable file_length

struct ConnectionListView: View {
  let serverLifecycle: any ServerLifecycleManaging
  @ObservedObject var discoveryService: PiholeDiscoveryService
  @ObservedObject var statusPoller: ServerStatusPoller
  @State private var sheetMode: SheetMode?
  @State private var showDeleteConfirmation = false
  @State private var showDeleteError = false
  @State private var serverToDelete: ServerConfig?
  @State private var checkingCertificateIDs: Set<UUID> = []
  @State private var certificateAlert: CertificateAlert?

  /// The certificate prompt or error awaiting an alert response.
  private enum CertificateAlert {
    case changed(server: ServerConfig, old: String?, new: String)
    case system(server: ServerConfig)
    case error(String)
  }

  private var filteredInstances: [PiholeDiscoveryService.DiscoveredInstance] {
    ConnectionListView.unconfiguredInstances(
      discoveryService.discoveredInstances,
      address: { $0.addr },
      servers: statusPoller.servers
    )
  }

  private var availableSection: ConnectionListView.AvailableSection {
    ConnectionListView.availableSection(
      serverCount: statusPoller.servers.count,
      isScanning: discoveryService.isScanning,
      hasInstances: !filteredInstances.isEmpty
    )
  }

  @ViewBuilder
  private func connectionRow(for server: ServerConfig) -> some View {
    ConnectionCardView(
      config: server,
      state: statusPoller.connectionStates[server.id],
      isChecking: statusPoller.checkingServerIDs.contains(server.id)
        || checkingCertificateIDs.contains(server.id),
      onEdit: { sheetMode = .edit(server) },
      onDelete: {
        serverToDelete = server
        showDeleteConfirmation = true
      },
      onReauthenticate: { sheetMode = .reauthenticate(server) },
      onCertificateAction: { handleCertificateAction(for: server) },
      onRetry: { await statusPoller.refreshServer(id: server.id) }
    )
    .overlay(
      RedContextMenu(
        config: server,
        editAction: { sheetMode = .edit(server) },
        deleteAction: {
          serverToDelete = server
          showDeleteConfirmation = true
        },
        reauthenticateAction: { sheetMode = .reauthenticate(server) },
        certificateAction: { handleCertificateAction(for: server) },
        retryAction: {
          Task { _ = await statusPoller.refreshServer(id: server.id) }
        },
        state: statusPoller.connectionStates[server.id]
      )
    )
  }

  private func handleCertificateAction(for server: ServerConfig) {
    switch CertificateIssue(config: server, state: statusPoller.connectionStates[server.id]) {
    case .insecureRedirect:
      if let httpsURL = ServerURLUtils.httpsURL(for: server.url) {
        sheetMode = .edit(server, prefillURL: httpsURL)
      } else {
        sheetMode = .edit(server)
      }
    case .certificateChanged, .certificateUntrusted:
      probeCertificateAndPrompt(for: server)
    case nil:
      break
    }
  }

  /// Probes with the UI's own budget, then asks before overwriting the saved
  /// decision. The probe itself saves nothing.
  private func probeCertificateAndPrompt(for server: ServerConfig) {
    guard !checkingCertificateIDs.contains(server.id) else { return }
    checkingCertificateIDs.insert(server.id)
    Task {
      defer { checkingCertificateIDs.remove(server.id) }
      do {
        let trust = try await withThrowingTimeout(seconds: 8) {
          try await serverLifecycle.checkCertificate(url: server.url)
        }
        switch trust {
        case .pinned(let sha256):
          if case .pinned(let saved) = server.trust, saved == sha256 {
            _ = await statusPoller.refreshServer(id: server.id)
          } else {
            certificateAlert = .changed(
              server: server,
              old: server.trust?.pinnedCertificateSHA256,
              new: sha256
            )
          }
        case .system:
          certificateAlert = .system(server: server)
        case nil:
          _ = await statusPoller.refreshServer(id: server.id)
        }
      } catch is CancellationError {
        // The view went away; nothing to report.
      } catch _ as TimeoutError {
        certificateAlert = .error(
          String(localized: "Timed out checking the server certificate (8s).")
        )
      } catch {
        certificateAlert = .error(
          String(localized: "Could not check the certificate: \(error.localizedDescription)")
        )
      }
    }
  }

  private func applyCertificateTrust(_ trust: ServerTrust, for server: ServerConfig) async {
    certificateAlert = nil
    guard
      serverLifecycle.replaceTrust(
        trust,
        for: server.id,
        expectedURL: server.url,
        expectedTrust: server.trust
      )
    else {
      certificateAlert = .error(String(localized: "Could not save the certificate. Try again."))
      return
    }
    _ = await statusPoller.refreshServer(id: server.id)
  }

  private var certificateAlertPresented: Binding<Bool> {
    Binding(
      get: { certificateAlert != nil },
      set: { if !$0 { certificateAlert = nil } }
    )
  }

  private var certificateAlertTitle: String {
    switch certificateAlert {
    case .changed(_, let old, _):
      if old == nil {
        return String(localized: "Trust This Certificate?")
      }
      return String(localized: "Trust the New Certificate?")
    case .system:
      return String(localized: "Certificate Now Trusted")
    case .error:
      return String(localized: "Certificate Check Failed")
    case nil:
      return ""
    }
  }

  private var certificateAlertMessage: String {
    switch certificateAlert {
    case .changed(let server, let old, let new):
      if old == nil {
        return ServerTrust.firstTrustPromptMessage(fingerprint: new)
      }
      let name = server.label ?? server.url
      let oldDisplay = old.map(ServerTrust.formattedFingerprint) ?? String(localized: "none")
      let newDisplay = ServerTrust.formattedFingerprint(new)
      return String(
        localized: """
          The certificate of \(name) changed. Only trust it if you replaced the certificate on your Pi-hole.

          Old: \(oldDisplay)
          New: \(newDisplay)
          """
      )
    case .system(let server):
      return String(localized: "macOS now trusts the certificate of \(server.label ?? server.url).")
    case .error(let message):
      return message
    case nil:
      return ""
    }
  }

  var body: some View {
    // --- Section 1: Existing connections ---
    Section {
      ForEach(statusPoller.servers) { server in
        connectionRow(for: server)
      }

      if ConnectionListView.canAddConnection(serverCount: statusPoller.servers.count) {
        Button {
          sheetMode = .add(prefillURL: nil)
        } label: {
          Label("New Connection", systemImage: "plus.circle")
            .font(.system(size: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundColor(.accentColor)
        .padding(.vertical, 4)
      }

      if ConnectionListView.showsMaxConnectionsMessage(serverCount: statusPoller.servers.count) {
        HStack(spacing: 6) {
          Image(systemName: "plus")
          Text("Maximum connections reached")
        }
        .font(.system(size: 11))
        .foregroundColor(.secondary)
        .opacity(0.4)
        .allowsHitTesting(false)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
      }
    } header: {
      VStack(alignment: .leading, spacing: 4) {
        Text("Your Pi-hole connections")
          .font(.headline)
        Text("Add and manage Pi-hole instances. Max 2 connections.")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
      .textCase(nil)
      .padding(.bottom, 4)
    }

    // --- Section 2: Instances Found ---
    Section {
      switch availableSection {
      case .slotsFilled:
        Text("All connection slots filled")
          .font(.system(size: 11))
          .foregroundColor(.secondary)
          .frame(height: 30)
      case .scanning:
        Text("Scanning your network...")
          .font(.system(size: 11))
          .foregroundColor(.secondary)
          .frame(height: 30)
      case .noneFound:
        Text("No Pi-hole instances found")
          .font(.system(size: 11))
          .foregroundColor(.secondary)
          .frame(height: 30)
      case .instances:
        ForEach(filteredInstances) { instance in
          DiscoveredRow(instance: instance) {
            sheetMode = .add(prefillURL: ConnectionListView.prefillURL(for: instance.addr))
          }
        }
      }
    } header: {
      HStack {
        Text("Available Instances")
          .font(.headline)
        Spacer()
        if discoveryService.isScanning {
          ProgressView()
            .controlSize(.small)
        }
      }
      .textCase(nil)
    } footer: {
      Text("Scans your local network and DNS servers when you visit this tab.")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .textCase(nil)
    }

    // --- Modals ---
    .sheet(item: $sheetMode) { mode in
      ConnectionSheet(
        mode: mode,
        serverCount: statusPoller.servers.count,
        onDismiss: { sheetMode = nil },
        onCancel: { sheetMode = nil },
        serverLifecycle: serverLifecycle
      )
    }
    .alert("Delete Connection", isPresented: $showDeleteConfirmation, presenting: serverToDelete) { server in
      Button("Cancel", role: .cancel) { serverToDelete = nil }
      Button("Delete", role: .destructive) {
        showDeleteError = !serverLifecycle.deleteServer(id: server.id)
        serverToDelete = nil
      }
    } message: { server in
      Text("Delete '\(server.label ?? server.url)'? This will disconnect it from the menu bar.")
    }
    .alert("Could Not Delete Connection", isPresented: $showDeleteError) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("The connection or its saved password could not be removed. The connection is still listed.")
    }
    .alert(certificateAlertTitle, isPresented: certificateAlertPresented) {
      switch certificateAlert {
      case .changed(let server, _, let new):
        Button("Trust") {
          Task { await applyCertificateTrust(.pinned(sha256: new), for: server) }
        }
        Button("Cancel", role: .cancel) {}
      case .system(let server):
        Button("Use System Trust") {
          Task { await applyCertificateTrust(.system, for: server) }
        }
        Button("Cancel", role: .cancel) {}
      case .error:
        Button("OK", role: .cancel) {}
      case nil:
        EmptyView()
      }
    } message: {
      Text(certificateAlertMessage)
    }

    // --- Lifecycle ---
    .task {
      statusPoller.pollNow()
      if ConnectionListView.shouldScan(serverCount: statusPoller.servers.count) {
        await discoveryService.scan()
      }
    }
    .onChange(of: statusPoller.servers.count) {
      guard ConnectionListView.shouldScan(serverCount: statusPoller.servers.count) else { return }
      Task { await discoveryService.scan() }
    }
    .onChange(of: sheetMode) { _, newMode in
      if newMode == nil {
        Task { statusPoller.pollNow() }
      }
    }
  }
}

// MARK: - Rules

extension ConnectionListView {
  /// The connection slot count the list enforces.
  ///
  /// Core keeps the same limit privately in `ServerLifecycleCoordinator`; this
  /// keeps today's hard-coded value so behaviour does not change (row 70).
  nonisolated private static let maxConnections = 2

  /// What the available-instances section shows.
  enum AvailableSection: Equatable, Sendable {
    case slotsFilled
    case scanning
    case noneFound
    case instances
  }

  /// The discovered instances that no saved server covers, in input order.
  ///
  /// A server hides an instance when its URL host equals the address
  /// (case-sensitive), or, for a URL without a host, when the raw URL contains
  /// the address (rows 66-69).
  nonisolated static func unconfiguredInstances<T>(
    _ instances: [T],
    address: (T) -> String,
    servers: [ServerConfig]
  ) -> [T] {
    instances.filter { instance in
      let instanceAddress = address(instance)
      return !servers.contains { server in
        guard let host = URLComponents(string: server.url)?.host else {
          return server.url.contains(instanceAddress)
        }
        return host == instanceAddress
      }
    }
  }

  nonisolated static func canAddConnection(serverCount: Int) -> Bool {
    serverCount < maxConnections
  }

  nonisolated static func shouldScan(serverCount: Int) -> Bool {
    serverCount < maxConnections
  }

  /// Whether the list shows its "maximum connections reached" row (row 73).
  nonisolated static func showsMaxConnectionsMessage(serverCount: Int) -> Bool {
    serverCount >= maxConnections
  }

  /// The available-instances section. Filled slots win over every other state
  /// (row 71).
  nonisolated static func availableSection(
    serverCount: Int,
    isScanning: Bool,
    hasInstances: Bool
  ) -> AvailableSection {
    if serverCount >= maxConnections { return .slotsFilled }
    if hasInstances { return .instances }
    return isScanning ? .scanning : .noneFound
  }

  /// The form prefill for a discovered instance (row 72).
  nonisolated static func prefillURL(for address: String) -> String {
    "http://\(address)"
  }
}

// MARK: - Discovered Row

private struct DiscoveredRow: View {
  let instance: PiholeDiscoveryService.DiscoveredInstance
  let onAdd: () -> Void

  @State private var isHovering = false

  var body: some View {
    HStack {
      Image(systemName: "shield.lefthalf.filled")
        .foregroundStyle(.green)
        .font(.system(size: 14))
      Button {
        NSWorkspace.shared.open(instance.adminURL)
      } label: {
        HStack(spacing: 3) {
          Text(instance.addr)
            .font(.system(size: 12, design: .monospaced))
          Image(systemName: "arrow.up.forward.square")
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            .padding(.leading, 2)
        }
      }
      .buttonStyle(.plain)
      .help("Open in your default browser")
      Spacer()
      Button("Add") { onAdd() }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .frame(height: 24)
        .opacity(isHovering ? 1 : 0)
        .disabled(!isHovering)
    }
    .padding(.horizontal, 2)
    .frame(height: 30)
    .contentShape(Rectangle())
    .onHover { isHovering = $0 }
    .listRowInsets(EdgeInsets())
  }
}
