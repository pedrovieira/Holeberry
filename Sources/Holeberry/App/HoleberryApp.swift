import AppKit
import Combine
import Defaults
import HoleberryCore
import OSLog
import Sparkle
import SwiftUI
import WidgetKit

@main
struct HoleberryApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self)
  var appDelegate

  var body: some Scene {
    WindowGroup(id: "hidden") {
      Color.clear
        .frame(width: 0, height: 0)
        .hidden()
    }
    .windowResizability(.contentSize)
    .defaultSize(width: 0, height: 0)
  }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
  private let logger = Logger(subsystem: Logger.appSubsystem, category: "app-delegate")
  private var menuBarController: MenuBarController?
  private var shortcutController: ShortcutController?
  private var unblockEndedNotifier: UnblockEndedNotifier?
  private var notificationCoordinator: NotificationCoordinator?
  private var gravityCadenceScheduler: (any GravityCadenceScheduling)?
  private var wakeObserver: (any NSObjectProtocol)?
  private var notificationServerCancellable: AnyCancellable?
  private var cadenceCancellable: AnyCancellable?
  private var agentAccessController: AgentAccessController?
  private var updaterController: SPUStandardUpdaterController?
  // Sparkle references its user-driver delegate weakly; keep it alive here.
  private var gentleUpdateReminderDelegate: GentleUpdateReminderDelegate?
  private var settingsWindowController: SettingsWindowController?
  private var pendingOpenSettingsFromWidget = false

  // MARK: - Composition Root (lazy var dependency graph)

  private lazy var appStorage = makeAppStorage()
  private lazy var tempUnblockStore = ConcreteTempUnblockStore(suite: .standard)
  private lazy var connectionStore: any ConnectionStoring = appStorage.storage ?? UnavailableConnectionStore()
  private lazy var serverRegistry = ServerRegistry()
  private lazy var serverLifecycle: ServerLifecycleCoordinator = {
    let writesSharedStore = appStorage.status == .shared
    return ServerLifecycleCoordinator(
      registry: serverRegistry,
      connections: connectionStore,
      tempUnblockStore: tempUnblockStore,
      allowsServerChanges: appStorage.status != .recovery
    ) {
      guard writesSharedStore else { return }
      WidgetCenter.shared.reloadAllTimelines()
    }
  }()
  private lazy var serverOperator = ServerOperator(registry: serverRegistry, connections: connectionStore)
  private lazy var domainUnblocks = DomainUnblockService(registry: serverRegistry)
  private lazy var browserDomainUnblocker = LiveBrowserDomainUnblocker(
    servers: serverOperator,
    history: serverOperator,
    unblocks: domainUnblocks,
    networkInterface: localIPResolver
  )
  private lazy var localIPResolver = LocalIPAddressResolver()
  private lazy var dnsServerResolver = EffectiveDNSServerResolver()
  private lazy var pollScheduler = TaskPollScheduler()
  private lazy var gravityUpdater = LiveGravityUpdater(serverOperator: serverOperator)
  private lazy var statusPoller = ServerStatusPoller(
    serverOperator: serverOperator,
    networkInterface: localIPResolver,
    pollingInterval: 30,
    scheduler: pollScheduler,
    timerManager: timerManager,
    gravityUpdater: gravityUpdater
  )
  private lazy var agentPermissionsStore: (any AgentPermissionsStoring)? = makeAgentPermissionsStore()
  private lazy var reachability = ReachabilityMonitor()
  private lazy var timerManager = TimerManager()
  private lazy var appFocusMonitor = AppFocusMonitor(
    notificationCenter: NSWorkspace.shared.notificationCenter
  ) { notification in
    guard
      let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
      let bundleIdentifier = application.bundleIdentifier
    else { return nil }
    return RunningApplicationInfo(
      bundleIdentifier: bundleIdentifier,
      processIdentifier: application.processIdentifier,
      bundleURL: application.bundleURL,
      launchDate: application.launchDate
    )
  }
  private lazy var permissionChecker = AutomationPermissionChecker()
  private lazy var scriptExecutor = LiveAppleScriptExecutor()
  private lazy var openFileLister = LiveProcessOpenFileLister()
  private lazy var urlFetchingStrategyFactory = BrowserActiveUrlFetchingStrategyFactory(
    permissionChecker: permissionChecker,
    scriptExecutor: scriptExecutor,
    openFileLister: openFileLister
  )
  private lazy var browserTabCoordinator = BrowserTabCoordinator(
    monitor: appFocusMonitor,
    strategyFactory: urlFetchingStrategyFactory
  )
  private lazy var discoveryService = PiholeDiscoveryService(
    networkInterface: localIPResolver,
    dnsServerResolver: dnsServerResolver
  )

  // swiftlint:disable:next function_body_length
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    serverLifecycle.start()
    domainUnblocks.start()
    // Legacy servers may lack a certificate decision; the loop must not block launch.
    serverLifecycle.startTrustBackfill()

    if appStorage.activatedNow {
      WidgetCenter.shared.reloadAllTimelines()
    }

    let notificationCoordinator = NotificationCoordinator(
      defaultsSuite: .standard,
      center: LiveUserNotificationCenter(),
      openSettings: { [weak self] in self?.settingsWindowController?.showWindow() },
      openUpdateAlert: { [weak self] in self?.updaterController?.checkForUpdates(nil) }
    )
    self.notificationCoordinator = notificationCoordinator
    let browserUnblockPresenter = BrowserDomainUnblockPresenter(
      unblocker: browserDomainUnblocker,
      notifier: notificationCoordinator,
      serverCatalog: serverOperator,
      unblockConfirmation: AllowedSiteAlert.confirmUnblockAnyway
    ) {
      BrowserUnblockSettings.isQueryHistoryCheckActive()
    }
    let gravityOutcomeNotifier = GravityOutcomeNotifier(
      notificationCoordinator: notificationCoordinator,
      serverCatalog: serverRegistry
    )

    let gravityCadenceScheduler = LiveGravityCadenceScheduler(
      triggerUpdate: { [statusPoller] in await statusPoller.applyGravityUpdate() },
      onOutcomes: { [gravityOutcomeNotifier] outcomes in gravityOutcomeNotifier.notify(outcomes) }
    )
    self.gravityCadenceScheduler = gravityCadenceScheduler
    // React to cadence changes without coupling the settings UI to the scheduler.
    cadenceCancellable = Defaults.publisher(.gravityUpdateCadence(suite: .standard))
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.gravityCadenceScheduler?.cadenceDidChange()
      }
    requestNotificationAuthorizationIfNeeded()

    // A fresh prompt once the first server is added; authorization is asked
    // only while .notDetermined.
    notificationServerCancellable = serverRegistry.serversPublisher
      .dropFirst()
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.requestNotificationAuthorizationIfNeeded()
      }

    // Start Sparkle updater with the standard UI and gentle reminders, so a
    // scheduled update in the background surfaces as a notification instead
    // of an alert the person may never notice.
    let gentleUpdateReminderDelegate = GentleUpdateReminderDelegate(
      notificationCoordinator: notificationCoordinator,
      isAutomaticUpdateCheckEnabled: { [weak self] in
        self?.updaterController?.updater.automaticallyChecksForUpdates ?? false
      },
      openUpdateAlert: { [weak self] in self?.updaterController?.checkForUpdates(nil) }
    )
    self.gentleUpdateReminderDelegate = gentleUpdateReminderDelegate
    let updaterController = SPUStandardUpdaterController(
      startingUpdater: true,
      updaterDelegate: nil,
      userDriverDelegate: gentleUpdateReminderDelegate
    )
    self.updaterController = updaterController

    let settingsWindowController = SettingsWindowController(
      serverLifecycle: serverLifecycle,
      updater: updaterController.updater,
      discoveryService: discoveryService,
      statusPoller: statusPoller,
      notificationCoordinator: notificationCoordinator,
      startupStatus: appStorage.status
    )
    self.settingsWindowController = settingsWindowController

    if pendingOpenSettingsFromWidget {
      pendingOpenSettingsFromWidget = false
      settingsWindowController.showWindow()
    }

    statusPoller.startPolling()
    startAgentAccess(gravityOutcomeNotifier: gravityOutcomeNotifier)

    // Catch up at launch and after wake (a one-shot task doesn't run while asleep).
    gravityCadenceScheduler.start()
    wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        self?.gravityCadenceScheduler?.checkNow()
      }
    }

    menuBarController = MenuBarController(
      timerManager: timerManager,
      serverOperator: serverOperator,
      domainUnblocker: domainUnblocks,
      browserUnblockPresenter: browserUnblockPresenter,
      reachability: reachability,
      statusMonitor: statusPoller,
      browserTabCoordinator: browserTabCoordinator,
      localIPAddressResolver: localIPResolver,
      updater: updaterController.updater,
      notificationCoordinator: notificationCoordinator,
      gravityOutcomeNotifier: gravityOutcomeNotifier,
      settingsWindowController: settingsWindowController
    )
    shortcutController = ShortcutController(
      serverCatalog: serverRegistry,
      domainUnblocker: domainUnblocks,
      browserUnblockPresenter: browserUnblockPresenter,
      browserTabCoordinator: browserTabCoordinator,
      statusMonitor: statusPoller,
      notificationCoordinator: notificationCoordinator,
      shortcutRegistrar: LiveShortcutRegistrar()
    )
    unblockEndedNotifier = UnblockEndedNotifier(
      statusMonitor: statusPoller,
      serverCatalog: serverRegistry,
      notificationCoordinator: notificationCoordinator,
      now: Date.init
    )
  }

  private func makeAgentPermissionsStore() -> (any AgentPermissionsStoring)? {
    do {
      let keychain = try KeychainManager.shared(
        accessGroup: try Bundle.main.sharedKeychainAccessGroup(),
        interactive: true
      )
      return KeychainAgentPermissionsStore(keychain: keychain)
    } catch {
      logger.error(
        "Agent access is off: shared Keychain unavailable: \(String(describing: error), privacy: .public)"
      )
      return nil
    }
  }

  private func startAgentAccess(gravityOutcomeNotifier: GravityOutcomeNotifier) {
    guard let permissionsStore = agentPermissionsStore else { return }
    let confirming = DecliningAgentConfirmation()
    let handler = AgentRequestHandler(
      serverOperator: serverOperator,
      blocking: statusPoller,
      unblocks: domainUnblocks,
      confirming: confirming,
      permissions: { permissionsStore.permissions },
      onGravityOutcomes: { [gravityOutcomeNotifier] outcomes in
        gravityOutcomeNotifier.notify(outcomes)
      }
    )
    let controller = AgentAccessController(
      permissionsStore: permissionsStore,
      confirming: confirming,
      scheduler: TaskPollScheduler()
    ) {
      #if DEBUG
        let path = AgentSocketLocation.path(
          home: FileManager.default.homeDirectoryForCurrentUser,
          isDebugBuild: true
        )
        let verifier: any PeerVerifying = SameUserPeerVerifier()
      #else
        let path = AgentSocketLocation.path(
          home: FileManager.default.homeDirectoryForCurrentUser,
          isDebugBuild: false
        )
        let verifier: any PeerVerifying = SignedPeerVerifier(
          expectedIdentifier: "me.pedrovieira.holeberry.cli"
        )
      #endif
      return AgentSocketListener(
        path: path,
        verifier: verifier
      ) { request in
        await handler.handle(request)
      }
    }
    agentAccessController = controller
    controller.start()
  }

  /// Asks for notification permission once a server is configured; the
  /// coordinator itself doesn't know about servers.
  private func requestNotificationAuthorizationIfNeeded() {
    guard !serverRegistry.servers.isEmpty else { return }
    notificationCoordinator?.requestAuthorizationIfNeeded()
  }

  /// A deliberate widget click opens the settings window instead of the hidden
  /// WindowGroup used to keep the SwiftUI app alive.
  func application(_ application: NSApplication, open urls: [URL]) {
    guard urls.contains(where: AppDeepLink.isSettingsURL) else { return }
    if let settingsWindowController {
      settingsWindowController.showWindow()
    } else {
      pendingOpenSettingsFromWidget = true
    }
  }

  private func makeAppStorage() -> AppStorageStartup.Outcome {
    // Share legacy dependencies; migrate once per launch.
    let legacySuite = UserDefaults.standard
    let legacySuiteName = Bundle.main.bundleIdentifier ?? Bundle.appIdentifier
    let legacyKeychain = KeychainManager()
    let migrator = StorageLegacyMigrator(
      legacySuite: legacySuite,
      legacySuiteName: legacySuiteName,
      legacyKeychain: legacyKeychain,
      shared: BundleSharedStorage.app
    )
    let outcome = AppStorageStartup(
      migrator: migrator,
      legacySuite: legacySuite,
      legacySuiteName: legacySuiteName,
      legacyKeychain: legacyKeychain
    ).start()
    if let problem = outcome.problem {
      logger.error("Shared storage setup problem: \(problem.localizedDescription, privacy: .public)")
    }
    return outcome
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    agentAccessController?.stop()
    Task {
      let finished = await runWithHardDeadline(seconds: 5) {
        await self.serverLifecycle.closeAll()
      }
      if !finished {
        logger.warning("Server connections did not close within 5 s; quitting anyway")
      }
      NSApp.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
}
