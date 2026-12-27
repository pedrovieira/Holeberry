import AppKit
import HoleberryCore
import SwiftUI

// MARK: - Shared Menu Builder

/// Selectors are identical across both coordinator classes, which both
/// implement `editTapped` / `deleteTapped` / `reauthenticateTapped` /
/// `certificateTapped` / `retryTapped`.
enum RedMenuSelectors {
  static let edit = Selector(("editTapped"))
  static let delete = Selector(("deleteTapped"))
  static let reauthenticate = Selector(("reauthenticateTapped"))
  static let certificate = Selector(("certificateTapped"))
  static let retry = Selector(("retryTapped"))
}

/// Builds the NSMenu used by both the button and the right-click overlay.
/// Gains state-aware recovery items: "Sign In Again…" for auth errors,
/// "Trust…” for certificate issues, and "Retry" for unreachable.
/// The existing "Edit…" item already covers editing the server, so no second
/// edit item is added. Menu items route via selectors to the coordinator's
/// closures — no actions are passed in.
enum RedMenuBuilder {
  static func makeMenu(
    config: ServerConfig,
    state: ServerConnectionState?,
    target: AnyObject
  ) -> NSMenu {
    let menu = NSMenu()

    if case .authError = state {
      let reauthItem = NSMenuItem(
        title: "Sign In Again…",
        action: RedMenuSelectors.reauthenticate,
        keyEquivalent: ""
      )
      reauthItem.target = target
      reauthItem.visibleImage = NSImage(
        systemSymbolName: "lock.fill", accessibilityDescription: "Sign In Again")
      menu.addItem(reauthItem)
    }

    if case .certificateRejected = state,
      let issue = CertificateIssue(config: config, state: state)
    {
      switch issue {
      case .untrustedRedirect:
        // The row menu's existing Edit… item is the action.
        break
      case .certificateChanged, .certificateUntrusted, .insecureRedirect:
        menu.addItem(makeCertificateItem(issue: issue, target: target))
      }
    }

    if case .unreachable = state {
      let retryItem = NSMenuItem(
        title: "Retry",
        action: RedMenuSelectors.retry,
        keyEquivalent: ""
      )
      retryItem.target = target
      retryItem.visibleImage = NSImage(
        systemSymbolName: "arrow.clockwise", accessibilityDescription: "Retry")
      menu.addItem(retryItem)
    }

    let editItem = NSMenuItem(
      title: "Edit…",
      action: RedMenuSelectors.edit,
      keyEquivalent: ""
    )
    editItem.target = target
    editItem.visibleImage = NSImage(
      systemSymbolName: "pencil", accessibilityDescription: "Edit")
    menu.addItem(editItem)

    menu.addItem(.separator())

    let deleteItem = NSMenuItem(
      title: "Delete",
      action: RedMenuSelectors.delete,
      keyEquivalent: ""
    )
    deleteItem.target = target
    let redConfig = NSImage.SymbolConfiguration(hierarchicalColor: .systemRed)
    deleteItem.visibleImage = NSImage(
      systemSymbolName: "trash", accessibilityDescription: "Delete"
    )?.withSymbolConfiguration(redConfig)
    deleteItem.attributedTitle = NSAttributedString(
      string: "Delete",
      attributes: [.foregroundColor: NSColor.systemRed]
    )

    menu.addItem(deleteItem)
    return menu
  }

  private static func makeCertificateItem(issue: CertificateIssue, target: AnyObject) -> NSMenuItem {
    let certificateItem = NSMenuItem(
      title: issue.cardActionTitle,
      action: RedMenuSelectors.certificate,
      keyEquivalent: ""
    )
    certificateItem.target = target
    certificateItem.visibleImage = NSImage(
      systemSymbolName: "lock.trianglebadge.exclamationmark",
      accessibilityDescription: issue.cardSubtitle)
    return certificateItem
  }
}

// MARK: - "···" Button

/// A macOS button that shows an NSMenu with a red "Delete" item.
///
/// SwiftUI `Menu` and `Button(role: .destructive)` do not render red on macOS
/// because `NSMenuItem` has no destructive style. This bridges AppKit to use
/// `NSAttributedString` with `.systemRed` on the Delete item.
struct RedMenuButton: NSViewRepresentable {
  let config: ServerConfig
  let editAction: () -> Void
  let deleteAction: () -> Void
  let reauthenticateAction: () -> Void
  let certificateAction: () -> Void
  let retryAction: () -> Void
  let state: ServerConnectionState?

  func makeNSView(context: Context) -> NSButton {
    let button = NSButton()
    button.title = "···"
    button.bezelStyle = .inline
    button.controlSize = .mini
    button.font = .systemFont(ofSize: 10, weight: .medium)
    button.toolTip = "More options"
    button.target = context.coordinator
    button.action = #selector(Coordinator.buttonClicked(_:))
    return button
  }

  func updateNSView(_ nsView: NSButton, context: Context) {
    context.coordinator.config = config
    context.coordinator.editAction = editAction
    context.coordinator.deleteAction = deleteAction
    context.coordinator.reauthenticateAction = reauthenticateAction
    context.coordinator.certificateAction = certificateAction
    context.coordinator.retryAction = retryAction
    context.coordinator.state = state
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(
      config: config,
      editAction: editAction,
      deleteAction: deleteAction,
      reauthenticateAction: reauthenticateAction,
      certificateAction: certificateAction,
      retryAction: retryAction,
      state: state
    )
  }

  @MainActor
  final class Coordinator: NSObject {
    var config: ServerConfig
    var editAction: () -> Void
    var deleteAction: () -> Void
    var reauthenticateAction: () -> Void
    var certificateAction: () -> Void
    var retryAction: () -> Void
    var state: ServerConnectionState?

    init(
      config: ServerConfig,
      editAction: @escaping () -> Void,
      deleteAction: @escaping () -> Void,
      reauthenticateAction: @escaping () -> Void,
      certificateAction: @escaping () -> Void,
      retryAction: @escaping () -> Void,
      state: ServerConnectionState?
    ) {
      self.config = config
      self.editAction = editAction
      self.deleteAction = deleteAction
      self.reauthenticateAction = reauthenticateAction
      self.certificateAction = certificateAction
      self.retryAction = retryAction
      self.state = state
    }

    @objc func buttonClicked(_ sender: NSButton) {
      let menu = RedMenuBuilder.makeMenu(
        config: config,
        state: state,
        target: self
      )
      menu.popUp(
        positioning: nil,
        at: NSPoint(x: 0, y: sender.bounds.height),
        in: sender
      )
    }

    @objc func editTapped() { editAction() }
    @objc func deleteTapped() { deleteAction() }
    @objc func reauthenticateTapped() { reauthenticateAction() }
    @objc func certificateTapped() { certificateAction() }
    @objc func retryTapped() { retryAction() }
  }
}

// MARK: - Right-Click Context Menu Overlay

/// A transparent overlay that shows the same red-menu on right-click.
/// Apply via `.overlay(RedContextMenu(...))` on the row.
struct RedContextMenu: NSViewRepresentable {
  let config: ServerConfig
  let editAction: () -> Void
  let deleteAction: () -> Void
  let reauthenticateAction: () -> Void
  let certificateAction: () -> Void
  let retryAction: () -> Void
  let state: ServerConnectionState?

  func makeNSView(context: Context) -> ContextMenuOverlayView {
    let view = ContextMenuOverlayView()
    view.coordinator = context.coordinator
    return view
  }

  func updateNSView(_ nsView: ContextMenuOverlayView, context: Context) {
    context.coordinator.config = config
    context.coordinator.editAction = editAction
    context.coordinator.deleteAction = deleteAction
    context.coordinator.reauthenticateAction = reauthenticateAction
    context.coordinator.certificateAction = certificateAction
    context.coordinator.retryAction = retryAction
    context.coordinator.state = state
  }

  func makeCoordinator() -> ContextMenuCoordinator {
    ContextMenuCoordinator(
      config: config,
      editAction: editAction,
      deleteAction: deleteAction,
      reauthenticateAction: reauthenticateAction,
      certificateAction: certificateAction,
      retryAction: retryAction,
      state: state
    )
  }

  @MainActor
  final class ContextMenuCoordinator: NSObject {
    var config: ServerConfig
    var editAction: () -> Void
    var deleteAction: () -> Void
    var reauthenticateAction: () -> Void
    var certificateAction: () -> Void
    var retryAction: () -> Void
    var state: ServerConnectionState?

    init(
      config: ServerConfig,
      editAction: @escaping () -> Void,
      deleteAction: @escaping () -> Void,
      reauthenticateAction: @escaping () -> Void,
      certificateAction: @escaping () -> Void,
      retryAction: @escaping () -> Void,
      state: ServerConnectionState?
    ) {
      self.config = config
      self.editAction = editAction
      self.deleteAction = deleteAction
      self.reauthenticateAction = reauthenticateAction
      self.certificateAction = certificateAction
      self.retryAction = retryAction
      self.state = state
    }

    @objc func editTapped() { editAction() }
    @objc func deleteTapped() { deleteAction() }
    @objc func reauthenticateTapped() { reauthenticateAction() }
    @objc func certificateTapped() { certificateAction() }
    @objc func retryTapped() { retryAction() }
  }
}

final class ContextMenuOverlayView: NSView {
  var coordinator: RedContextMenu.ContextMenuCoordinator?

  override func rightMouseDown(with event: NSEvent) {
    guard let coordinator else {
      super.rightMouseDown(with: event)
      return
    }
    let menu = RedMenuBuilder.makeMenu(
      config: coordinator.config,
      state: coordinator.state,
      target: coordinator
    )
    let point = convert(event.locationInWindow, from: nil)
    menu.popUp(positioning: nil, at: point, in: self)
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    // Only intercept right-clicks; pass everything else through to SwiftUI.
    if NSApp.currentEvent?.type == .rightMouseDown {
      return self
    }
    return nil
  }
}
