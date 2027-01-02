import AppKit
import HoleberryCore
import SwiftUI

struct AgentSettingsView: View {
  @ObservedObject var model: AgentSettingsModel

  @State private var showingAgentInfo = false

  var body: some View {
    Group {
      Section {
        VStack(alignment: .leading) {
          HStack(spacing: 6) {
            AgentAccessTitle(isOn: model.permissions.isEnabled)

            Button {
              showingAgentInfo.toggle()
            } label: {
              Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showingAgentInfo) {
              AgentAccessInfoPopover()
            }
            .accessibilityLabel("About agent access")

            Spacer()

            Toggle("", isOn: enabledBinding)
              .labelsHidden()
              .accessibilityLabel("Allow AI agents to use Holeberry")
          }

          Text(accessDescription)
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
          Picker("Permission", selection: levelBinding) {
            Text("Read only").tag(AgentAccessLevel.readOnly)
            Text("Read & write").tag(AgentAccessLevel.readAndWrite)
          }
          .pickerStyle(.menu)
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

  // A grouped Form ignores .animation(value:) on a Section, so the change itself must be animated.
  private var enabledBinding: Binding<Bool> {
    Binding(
      get: { model.permissions.isEnabled },
      set: { isEnabled in
        withAnimation(.easeInOut(duration: 0.25)) {
          model.set(\.isEnabled, to: isEnabled)
        }
      }
    )
  }

  private var levelBinding: Binding<AgentAccessLevel> {
    Binding(
      get: { model.permissions.level },
      set: { model.set(\.level, to: $0) }
    )
  }

  private var accessDescription: LocalizedStringKey {
    guard model.permissions.isEnabled else {
      return "Agents can read your Pi-hole data. You choose if they can also change it."
    }
    switch model.permissions.level {
    case .readOnly:
      return "Agents can read your Pi-hole data. They cannot change anything."
    case .readAndWrite:
      return "Agents can read your Pi-hole data, pause and resume blocking, unblock domains, and update Gravity."
    }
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

private struct AgentAccessInfoPopover: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("AI Agent Access")
        .font(.system(size: 12, weight: .semibold))

      infoBlock(
        heading: "What agents can see",
        body: """
          Server addresses, statistics, blocked domains, and device names and IP addresses. \
          Agents can send this data to their AI provider.
          """
      )

      infoBlock(
        heading: "Holeberry must be open",
        body: "Agents use the `holeberry` command, which works only while Holeberry is running."
      )

      infoBlock(
        heading: "More than one Pi-hole",
        body: """
          By default, actions go to all your Pi-holes, the same as from the menu. \
          If a pause or an unblock fails to reach one, Holeberry tries again and tells the agent if it still fails.
          """
      )
    }
    .padding(12)
    .frame(width: 260)
    .fixedSize(horizontal: false, vertical: true)
  }

  private func infoBlock(heading: LocalizedStringKey, body: LocalizedStringKey) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(heading)
        .font(.system(size: 11, weight: .medium))
        .foregroundColor(.primary)

      Text(body)
        .font(.system(size: 11))
        .foregroundColor(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}
