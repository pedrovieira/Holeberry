import AppKit
import Foundation
import HoleberryCore
import HoleberryCoreTestSupport
import Testing

/// Records which menu action ran, in order.
@MainActor
private final class MenuActionRecorder {
  var calls: [String] = []
}

/// One certificate issue with the config that produces it.
private struct CertificateMenuCase {
  let config: ServerConfig
  let issue: CertificateIssue
}

@MainActor
@Suite("Red menu builder")
struct RedMenuBuilderTests {
  private let changedConfig = ServerConfig(
    label: "Home",
    url: "https://pi.hole",
    version: .v6,
    trust: .pinned(sha256: "AB")
  )
  private let untrustedConfig = ServerConfig(
    label: "Home",
    url: "https://pi.hole",
    version: .v6
  )
  private let httpConfig = ServerConfig(label: "Home", url: "http://pi.hole", version: .v6)

  /// Item titles with a placeholder for separators.
  private func titles(_ menu: NSMenu) -> [String] {
    menu.items.map { $0.isSeparatorItem ? "—" : $0.title }
  }

  private func buttonCoordinator(
    recorder: MenuActionRecorder,
    state: ServerConnectionState?
  ) -> RedMenuButton.Coordinator {
    RedMenuButton.Coordinator(
      config: untrustedConfig,
      editAction: { recorder.calls.append("edit") },
      deleteAction: { recorder.calls.append("delete") },
      reauthenticateAction: { recorder.calls.append("reauthenticate") },
      certificateAction: { recorder.calls.append("certificate") },
      retryAction: { recorder.calls.append("retry") },
      state: state
    )
  }

  private func contextCoordinator(
    recorder: MenuActionRecorder,
    state: ServerConnectionState?
  ) -> RedContextMenu.ContextMenuCoordinator {
    RedContextMenu.ContextMenuCoordinator(
      config: untrustedConfig,
      editAction: { recorder.calls.append("edit") },
      deleteAction: { recorder.calls.append("delete") },
      reauthenticateAction: { recorder.calls.append("reauthenticate") },
      certificateAction: { recorder.calls.append("certificate") },
      retryAction: { recorder.calls.append("retry") },
      state: state
    )
  }

  // MARK: - Menu shape

  @Test("nil and healthy states show Edit…, a separator, then Delete")
  func plainMenu() {
    let target = NSObject()
    let expected = ["Edit…", "—", "Delete"]
    #expect(titles(RedMenuBuilder.makeMenu(config: httpConfig, state: nil, target: target)) == expected)
    #expect(
      titles(RedMenuBuilder.makeMenu(config: httpConfig, state: .healthy, target: target))
        == expected
    )
  }

  @Test("every auth failure offers Sign In Again first")
  func authErrorMenu() {
    let reasons: [AuthFailureReason] = [
      .missingCredential,
      .passwordMayHaveChanged,
      .authenticationFailed,
      .totpRequired,
      .rateLimited,
      .sessionLimitReached
    ]
    for reason in reasons {
      let menu = RedMenuBuilder.makeMenu(
        config: httpConfig,
        state: .authError(reason: reason),
        target: NSObject()
      )
      #expect(titles(menu) == ["Sign In Again…", "Edit…", "—", "Delete"])
    }
  }

  @Test("unreachable offers Retry, with or without a last-seen date")
  func unreachableMenu() {
    let now = Date(timeIntervalSince1970: 1_000)
    for state in [ServerConnectionState.unreachable(lastSeen: nil), .unreachable(lastSeen: now)] {
      let menu = RedMenuBuilder.makeMenu(config: httpConfig, state: state, target: NSObject())
      #expect(titles(menu) == ["Retry", "Edit…", "—", "Delete"])
    }
  }

  @Test("each certificate issue titles its action")
  func certificateMenu() {
    let cases = [
      CertificateMenuCase(
        config: changedConfig,
        issue: .certificateChanged
      ),
      CertificateMenuCase(
        config: untrustedConfig,
        issue: .certificateUntrusted
      ),
      CertificateMenuCase(
        config: httpConfig,
        issue: .insecureRedirect
      )
    ]
    for menuCase in cases {
      let menu = RedMenuBuilder.makeMenu(
        config: menuCase.config,
        state: .certificateRejected(lastSeen: nil),
        target: NSObject()
      )
      #expect(titles(menu) == [menuCase.issue.cardActionTitle, "Edit…", "—", "Delete"])
      let certificateItem = menu.items[0]
      #expect(certificateItem.image != nil)
      #expect(certificateItem.image?.accessibilityDescription == menuCase.issue.cardSubtitle)
    }
  }

  @Test("an untrusted redirect adds no certificate item")
  func untrustedRedirectMenu() {
    let menu = RedMenuBuilder.makeMenu(
      config: changedConfig,
      state: .certificateRejected(lastSeen: nil, host: "proxy.home"),
      target: NSObject()
    )
    #expect(titles(menu) == ["Edit…", "—", "Delete"])
  }

  @Test("Delete keeps its red attributed title")
  func deleteTitleIsRed() {
    let menu = RedMenuBuilder.makeMenu(config: httpConfig, state: .healthy, target: NSObject())
    let deleteItem = menu.items[2]
    #expect(deleteItem.attributedTitle?.string == "Delete")
    let color =
      deleteItem.attributedTitle?.attribute(
        .foregroundColor,
        at: 0,
        effectiveRange: nil
      ) as? NSColor
    #expect(color == .systemRed)
  }

  // MARK: - Wiring

  @Test("every item targets the coordinator and enables after update")
  func itemsTargetCoordinator() {
    let cases: [(state: ServerConnectionState, actions: [Selector])] = [
      (
        .authError(reason: .totpRequired),
        [RedMenuSelectors.reauthenticate, RedMenuSelectors.edit, RedMenuSelectors.delete]
      ),
      (
        .unreachable(lastSeen: nil),
        [RedMenuSelectors.retry, RedMenuSelectors.edit, RedMenuSelectors.delete]
      ),
      (
        .certificateRejected(lastSeen: nil),
        [RedMenuSelectors.certificate, RedMenuSelectors.edit, RedMenuSelectors.delete]
      )
    ]
    for menuCase in cases {
      let recorder = MenuActionRecorder()
      let buttonTarget = buttonCoordinator(recorder: recorder, state: menuCase.state)
      expectItemsTarget(
        RedMenuBuilder.makeMenu(
          config: untrustedConfig,
          state: menuCase.state,
          target: buttonTarget
        ),
        target: buttonTarget,
        actions: menuCase.actions
      )

      let contextTarget = contextCoordinator(recorder: recorder, state: menuCase.state)
      expectItemsTarget(
        RedMenuBuilder.makeMenu(
          config: untrustedConfig,
          state: menuCase.state,
          target: contextTarget
        ),
        target: contextTarget,
        actions: menuCase.actions
      )
    }
  }

  private func expectItemsTarget(_ menu: NSMenu, target: AnyObject, actions: [Selector]) {
    // NSMenu.update() validates against the shared application; a test process
    // has none until it is asked for.
    _ = NSApplication.shared
    menu.update()
    let items = menu.items.filter { !$0.isSeparatorItem }
    #expect(items.count == actions.count)
    for (item, action) in zip(items, actions) {
      #expect(item.target === target)
      #expect(item.action == action)
      #expect(item.isEnabled)
      #expect(item.image != nil)
    }
  }

  @Test("the button coordinator runs only the matching closure")
  func buttonCoordinatorSelectors() {
    let selectors: [(String, Selector)] = [
      ("edit", RedMenuSelectors.edit),
      ("delete", RedMenuSelectors.delete),
      ("reauthenticate", RedMenuSelectors.reauthenticate),
      ("certificate", RedMenuSelectors.certificate),
      ("retry", RedMenuSelectors.retry)
    ]
    for (name, selector) in selectors {
      let recorder = MenuActionRecorder()
      let coordinator = buttonCoordinator(recorder: recorder, state: .unreachable(lastSeen: nil))
      #expect(coordinator.responds(to: selector))
      _ = coordinator.perform(selector)
      #expect(recorder.calls == [name])
    }
  }

  @Test("the context coordinator runs only the matching closure")
  func contextCoordinatorSelectors() {
    let selectors: [(String, Selector)] = [
      ("edit", RedMenuSelectors.edit),
      ("delete", RedMenuSelectors.delete),
      ("reauthenticate", RedMenuSelectors.reauthenticate),
      ("certificate", RedMenuSelectors.certificate),
      ("retry", RedMenuSelectors.retry)
    ]
    for (name, selector) in selectors {
      let recorder = MenuActionRecorder()
      let coordinator = contextCoordinator(recorder: recorder, state: .unreachable(lastSeen: nil))
      #expect(coordinator.responds(to: selector))
      _ = coordinator.perform(selector)
      #expect(recorder.calls == [name])
    }
  }
}
