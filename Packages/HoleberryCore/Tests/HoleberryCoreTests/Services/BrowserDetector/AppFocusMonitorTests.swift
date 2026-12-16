import AppKit
import Foundation
import Testing

@testable import HoleberryCore

@MainActor
@Suite("AppFocusMonitor")
struct AppFocusMonitorTests {
  private let notificationCenter = NotificationCenter()

  private func makeMonitor() -> AppFocusMonitor {
    AppFocusMonitor(
      notificationCenter: notificationCenter
    ) { notification in
      notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? RunningApplicationInfo
    }
  }

  // MARK: - Helpers

  private func postActivation(
    bundleID: String,
    pid: pid_t = 100,
    bundleURL: URL? = nil,
    launchDate: Date? = nil
  ) {
    notificationCenter.post(
      name: NSWorkspace.didActivateApplicationNotification,
      object: nil,
      userInfo: [
        NSWorkspace.applicationUserInfoKey: makeInfo(
          bundleID: bundleID,
          pid: pid,
          bundleURL: bundleURL,
          launchDate: launchDate
        )
      ]
    )
  }

  private func postTermination(bundleID: String, pid: pid_t = 100) {
    notificationCenter.post(
      name: NSWorkspace.didTerminateApplicationNotification,
      object: nil,
      userInfo: [NSWorkspace.applicationUserInfoKey: makeInfo(bundleID: bundleID, pid: pid)]
    )
  }

  private func makeInfo(
    bundleID: String,
    pid: pid_t,
    bundleURL: URL? = nil,
    launchDate: Date? = nil
  ) -> RunningApplicationInfo {
    RunningApplicationInfo(
      bundleIdentifier: bundleID,
      processIdentifier: pid,
      bundleURL: bundleURL,
      launchDate: launchDate
    )
  }

  // MARK: - Activation

  @Test("Sets lastSeenProcess when a known browser is activated")
  func knownBrowserActivation() {
    let monitor = makeMonitor()

    postActivation(bundleID: Browser.chrome.bundleID)

    #expect(monitor.lastSeenProcess?.browser == .chrome)
  }

  @Test("Does not set lastSeenProcess for a non-browser app")
  func nonBrowserActivation() {
    let monitor = makeMonitor()

    postActivation(bundleID: "com.apple.Terminal")

    #expect(monitor.lastSeenProcess?.browser == nil)
  }

  @Test("Does not set lastSeenProcess for an unknown bundle ID")
  func unknownBundleActivation() {
    let monitor = makeMonitor()

    postActivation(bundleID: "com.unknown.FooBar")

    #expect(monitor.lastSeenProcess?.browser == nil)
  }

  @Test("Does not clear lastSeenProcess when a non-browser app is focused")
  func nonBrowserActivationAfterBrowser() {
    let monitor = makeMonitor()

    postActivation(bundleID: Browser.chrome.bundleID)
    #expect(monitor.lastSeenProcess?.browser == .chrome)

    postActivation(bundleID: "com.apple.Terminal")

    #expect(monitor.lastSeenProcess?.browser == .chrome)
  }

  @Test("Tracks the latest browser on sequential activations")
  func tracksLatestBrowser() {
    let monitor = makeMonitor()

    postActivation(bundleID: Browser.chrome.bundleID)
    #expect(monitor.lastSeenProcess?.browser == .chrome)

    postActivation(bundleID: Browser.firefox.bundleID)
    #expect(monitor.lastSeenProcess?.browser == .firefox)

    postActivation(bundleID: Browser.safari.bundleID)
    #expect(monitor.lastSeenProcess?.browser == .safari)
  }

  @Test("Records the process identifier, bundle URL, and launch date")
  func activationRecordsProcess() {
    let monitor = makeMonitor()
    let bundleURL = URL(fileURLWithPath: "/Applications/Firefox.app")
    let launchDate = Date(timeIntervalSince1970: 1_700_000_000)

    postActivation(
      bundleID: Browser.firefox.bundleID,
      pid: 4242,
      bundleURL: bundleURL,
      launchDate: launchDate
    )

    #expect(monitor.lastSeenProcess?.browser == .firefox)
    #expect(monitor.lastSeenProcess?.application.processIdentifier == 4242)
    #expect(monitor.lastSeenProcess?.application.bundleURL == bundleURL)
    #expect(monitor.lastSeenProcess?.application.launchDate == launchDate)
  }

  @Test("BrowserProcess returns nil for a non-browser bundle ID")
  func browserProcessRejectsNonBrowserBundleID() {
    let info = RunningApplicationInfo(
      bundleIdentifier: "com.apple.Terminal",
      processIdentifier: 100,
      bundleURL: nil,
      launchDate: nil
    )
    #expect(BrowserProcess(application: info) == nil)
  }

  @Test("Two processes of one browser are told apart by pid")
  func tracksLatestProcessOfSameBrowser() {
    let monitor = makeMonitor()

    postActivation(bundleID: Browser.firefox.bundleID, pid: 100)
    #expect(monitor.lastSeenProcess?.application.processIdentifier == 100)

    postActivation(bundleID: Browser.firefox.bundleID, pid: 200)
    #expect(monitor.lastSeenProcess?.application.processIdentifier == 200)
  }

  @Test("Two activations in a row update the process before the notification returns")
  func consecutiveActivationsUpdateSynchronously() {
    let monitor = makeMonitor()

    postActivation(bundleID: Browser.firefox.bundleID, pid: 100)
    postActivation(bundleID: Browser.firefox.bundleID, pid: 200)

    #expect(monitor.lastSeenProcess?.application.processIdentifier == 200)
  }

  // MARK: - Termination

  @Test("Clears lastSeenProcess when the tracked browser terminates")
  func terminationOfTrackedBrowser() {
    let monitor = makeMonitor()

    postActivation(bundleID: Browser.chrome.bundleID)
    #expect(monitor.lastSeenProcess?.browser == .chrome)

    postTermination(bundleID: Browser.chrome.bundleID)

    #expect(monitor.lastSeenProcess?.browser == nil)
  }

  @Test("Does not clear lastSeenProcess when a different browser terminates")
  func terminationOfUntrackedBrowser() {
    let monitor = makeMonitor()

    postActivation(bundleID: Browser.chrome.bundleID)
    #expect(monitor.lastSeenProcess?.browser == .chrome)

    postTermination(bundleID: Browser.firefox.bundleID)

    #expect(monitor.lastSeenProcess?.browser == .chrome)
  }

  @Test("Does not clear the tracked process when another pid of the same browser terminates")
  func terminationOfOtherProcessOfSameBrowser() {
    let monitor = makeMonitor()

    postActivation(bundleID: Browser.firefox.bundleID, pid: 100)
    #expect(monitor.lastSeenProcess?.application.processIdentifier == 100)

    postTermination(bundleID: Browser.firefox.bundleID, pid: 200)

    #expect(monitor.lastSeenProcess?.application.processIdentifier == 100)
  }

  @Test("Clears the tracked process when its pid terminates")
  func terminationOfTrackedProcessById() {
    let monitor = makeMonitor()

    postActivation(bundleID: Browser.firefox.bundleID, pid: 300)
    #expect(monitor.lastSeenProcess?.application.processIdentifier == 300)

    postTermination(bundleID: Browser.firefox.bundleID, pid: 300)

    #expect(monitor.lastSeenProcess == nil)
  }

  @Test("Does nothing when an unknown bundle terminates and lastSeenProcess is nil")
  func terminationWhenNoBrowserTracked() {
    let monitor = makeMonitor()

    postTermination(bundleID: Browser.chrome.bundleID)

    #expect(monitor.lastSeenProcess?.browser == nil)
  }

  @Test("Posts with nil userInfo do not crash or change state")
  func nilUserInfoNotification() {
    let monitor = makeMonitor()

    // Post without userInfo — extractor returns nil
    notificationCenter.post(
      name: NSWorkspace.didActivateApplicationNotification,
      object: nil
    )

    #expect(monitor.lastSeenProcess?.browser == nil)
  }
}
