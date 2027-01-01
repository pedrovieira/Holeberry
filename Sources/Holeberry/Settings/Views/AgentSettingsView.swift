import AppKit
import HoleberryCore
import SwiftUI

struct AgentSettingsView: View {
  @ObservedObject var model: AgentSettingsModel

  var body: some View {
    Group {
      Section {
        VStack(alignment: .leading) {
          Toggle("Allow AI agents to use Holeberry", isOn: binding(for: \.isEnabled))
          Text(
            """
            Agents can see server addresses, statistics, blocked domains and device names. \
            They can change only what you turn on here.
            """
          )
          .font(.callout)
          .foregroundColor(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        }
        .alert(
          model.alert?.title ?? "",
          isPresented: alertPresented,
          presenting: model.alert
        ) { _ in
          Button("OK", role: .cancel) {}
        } message: { alert in
          Text(alert.message)
        }

        if model.permissions.isEnabled {
          Toggle("Pause and resume blocking", isOn: binding(for: \.allowsBlockingChanges))
          Toggle("Unblock domains", isOn: binding(for: \.allowsDomainUnblocks))
          Toggle("Update Gravity", isOn: binding(for: \.allowsGravityUpdates))
        }
      }

      Section("Install") {
        installItem(
          .command,
          title: String(localized: "Command line tool"),
          referenceTitle: String(localized: "CLI Reference"),
          referenceURL: SettingsLinks.commandLineReferenceURL(
            releaseVersion: Bundle.main.releaseVersionNumber
          )
        )
        installItem(
          .skill,
          title: String(localized: "Agent skill"),
          referenceTitle: String(localized: "Skill Reference"),
          referenceURL: SettingsLinks.skillReferenceURL(
            releaseVersion: Bundle.main.releaseVersionNumber
          )
        )
      }
    }
    .task {
      model.refreshInstallStates()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
      guard (notification.object as? NSWindow)?.identifier?.rawValue == "Settings" else { return }
      model.refreshInstallStates()
    }
  }

  private var alertPresented: Binding<Bool> {
    Binding(
      get: { model.alert != nil },
      set: { isPresented in
        if !isPresented {
          model.alert = nil
        }
      }
    )
  }

  private func binding(for keyPath: WritableKeyPath<AgentPermissions, Bool>) -> Binding<Bool> {
    Binding(
      get: { model.permissions[keyPath: keyPath] },
      set: { model.set(keyPath, to: $0) }
    )
  }

  private func installItem(
    _ item: AgentInstallItem,
    title: String,
    referenceTitle: String,
    referenceURL: URL?
  ) -> some View {
    let row = AgentInstallRow(
      state: model.installStates[item] ?? .notInstalled,
      isBusy: model.busyItems.contains(item)
    )
    return VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(title)
          .lineLimit(1)
        Spacer(minLength: 8)
        Text(row.status)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.trailing)
          .fixedSize(horizontal: false, vertical: true)
        Button(row.buttonTitle) {
          Task { await model.performAction(for: item) }
        }
        .disabled(!row.isButtonEnabled)
        .layoutPriority(1)
        .accessibilityLabel(Text(verbatim: "\(row.buttonTitle) \(title)"))
      }
      referenceLink(referenceTitle, url: referenceURL)
    }
  }

  private func referenceLink(_ title: String, url: URL?) -> some View {
    Button {
      if let url {
        NSWorkspace.shared.open(url)
      }
    } label: {
      HStack(spacing: 3) {
        Text(title)
        Image(systemName: "arrow.up.right")
          .font(.system(size: 9))
          .accessibilityHidden(true)
      }
    }
    .buttonStyle(.plain)
    .font(.system(size: 11))
    .foregroundColor(.accentColor)
  }
}
