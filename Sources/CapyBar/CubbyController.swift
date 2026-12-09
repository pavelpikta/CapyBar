import AppKit
import CapyBarCore
import Observation
import os

private let logger = Log.logger("controller")

/// Event-driven only: it reacts to app launches and quits and to user actions; nothing
/// runs on a repeating timer.
@MainActor
@Observable
final class CubbyController {

    struct AppEntry: Identifiable {
        let bundleID: String
        let name: String
        let icon: NSImage?
        /// False for a hidden app that is not running: it is listed so the user still
        /// sees everything in the cubby and can take it out.
        var isRunning = true
        var id: String { bundleID }
    }

    struct PanelEntry: Identifiable {
        let bundleID: String
        /// Nil for a hidden app that is not running: it has no menu bar icon to open,
        /// so clicking it launches the app instead.
        let item: MenuBarItem?
        /// Set for a hidden app that runs but whose icons the scan did not find (see
        /// `Allowlist.needsUnscannedEntry`). Clicking it reveals the app first and looks
        /// for its icon then.
        var pid: pid_t? = nil
        let title: String
        let icon: NSImage?
        var isRunning: Bool { item != nil || pid != nil }
        var id: String {
            if let item { return item.id }
            return pid != nil ? "unscanned:\(bundleID)" : "notRunning:\(bundleID)"
        }
    }

    /// Delays of the one-shot checks for a status item after a never-seen app launches.
    static let newAppChecks: [Duration] = [.seconds(3), .seconds(10)]
    /// Candidates are dropped right after the last check.
    static let candidateLifetime: Duration = .seconds(11)
    static let launchDebounce: Duration = .milliseconds(500)
    /// How long a revealed app that was never laid out may take to publish its icons.
    static let revealTimeout: TimeInterval = 1.5
    /// A click on an icon that fails this soon brings the panel back with the reason.
    /// Later, the user has likely moved on, and the reason waits for the next opening.
    static let failureReopenWindow: Duration = .seconds(5)

    // Derived lists are rebuilt only when their inputs change, never per SwiftUI render.
    private(set) var appEntries: [AppEntry] = []
    private(set) var panelEntries: [PanelEntry] = []
    private(set) var hidden: Set<String>
    private(set) var appOrder: [String]
    private(set) var isScanning = false
    private(set) var isBusy = false
    /// A move to /Applications started from the panel is under way.
    private(set) var isMoving = false
    /// The last thing that happened, until the panel has shown it (see `PanelNotes`).
    private(set) var notes = PanelNotes()
    /// Why hiding doesn't work right now. Unlike a note it stays while it holds, and
    /// goes once hiding works again or nothing needs hiding.
    private(set) var hidingProblem: String?
    private(set) var isTrusted = MenuBarScanner.isTrusted
    /// On while registered, also when macOS still waits for the user's approval.
    private(set) var opensAtLogin = false
    private(set) var loginItemNeedsApproval = false

    /// Nothing was remembered before this launch.
    let isFirstRun: Bool
    /// Called once Accessibility is granted while CapyBar runs.
    @ObservationIgnored var onTrustGranted: (() -> Void)?
    /// Makes the panel take keystrokes (set by the status item, which owns the panel).
    @ObservationIgnored var takeKeyboard: (() -> Void)?
    /// Opens the panel (set by the status item), to show why a click on an icon failed.
    @ObservationIgnored var showPanel: (() -> Void)?
    /// Called when the shortcut changes, so the status item's tooltip can show it.
    @ObservationIgnored var onHotkeyChange: (() -> Void)?

    var hideNewApps: Bool {
        didSet { prefs.hideNewApps = hideNewApps }
    }

    /// Hidden apps that are not running also appear in the cubby, greyed out.
    var showsNotRunningApps: Bool {
        didSet {
            guard showsNotRunningApps != oldValue else { return }
            prefs.showsNotRunningApps = showsNotRunningApps
            rebuildEntries()
        }
    }

    /// A shield on the capybara while a VPN is connected, and the VPN's row in the panel.
    var showsVPNStatus: Bool {
        didSet {
            guard showsVPNStatus != oldValue else { return }
            prefs.showsVPNStatus = showsVPNStatus
            if showsVPNStatus {
                networkWatch.start()
            } else {
                networkWatch.stop()
                setVPN(nil)
            }
        }
    }

    /// The VPN to show; nil when none is set up or showing it is off.
    private(set) var vpn: VPNStatus?
    /// Called when `vpn` changes, so the status item can redraw the capybara.
    @ObservationIgnored var onVPNChange: (() -> Void)?

    /// What uses the microphone or camera, shown as an orange or green dot on the capybara
    /// and a row in the panel. Hiding hides macOS's own pill for it, so the row opens the
    /// pill's menu instead. Always on: macOS's own indicator can't be turned off either.
    private(set) var capture = CaptureStatus()
    /// Called when `capture` changes, so the status item can redraw the capybara.
    @ObservationIgnored var onCaptureChange: (() -> Void)?

    /// Reset when the panel closes.
    var showsSettings = false

    /// The settings' own switches and links, in the order drawn under the apps, for the
    /// keyboard.
    enum OptionRow: String, CaseIterable {
        /// The tiles, left to right, then the card's rows.
        case hideNewApps, vpnStatus, checksForUpdates, shortcut, showsNotRunningApps, openAtLogin
        /// The link to Login Items, only while macOS waits for the user's approval.
        case loginApproval
        /// The buttons to System Settings under the card, left to right.
        case menuBarSettings, loginItemsSettings

        /// The tiles, which `allCases` lists first. Three fit the panel's width.
        static let tiles: [OptionRow] = [.hideNewApps, .vpnStatus, .checksForUpdates]
        /// The buttons to System Settings, which `allCases` lists last, side by side like
        /// the tiles.
        static let systemSettings: [OptionRow] = [.menuBarSettings, .loginItemsSettings]

        /// The row's ID among the settings rows. A bundle ID holds only letters, digits,
        /// "-" and ".", so the "#" keeps an app named like an option from sharing its ID.
        var rowID: String { "#" + rawValue }

        init?(rowID: String) {
            guard rowID.hasPrefix("#") else { return nil }
            self.init(rawValue: String(rowID.dropFirst()))
        }
    }

    /// The zone Tab or an arrow chose, while the panel still shows it. The navigator hears of a zone
    /// going only at the next key, so the views ask here.
    var panelFocus: PanelNavigator.Zone? {
        navigator.focus.flatMap { panelZones.contains($0) ? $0 : nil }
    }

    /// The settings row the keyboard chose (a bundle ID or an `OptionRow.rowID`), while the
    /// focus is on the rows.
    var focusedSettingsRowID: String? {
        panelFocus == .settingsRows ? navigator.rowID : nil
    }

    func isFocused(_ option: OptionRow) -> Bool {
        focusedSettingsRowID == option.rowID
    }

    func isFocused(_ entry: AppEntry) -> Bool {
        focusedSettingsRowID == entry.bundleID
    }

    /// Nothing is hidden yet: the panel offers Choose Apps… where the icons would be.
    var showsChooseApps: Bool {
        isReady && !isPaused && panelEntries.isEmpty && !isScanning && hidden.isEmpty && !showsSettings
    }

    /// The panel's keyboard state: search query, matches, selection, search field.
    private(set) var navigator = PanelNavigator(columns: PanelMetrics.columns)

    /// What the panel shows: the icons that match the search, best first.
    var visibleEntries: [PanelEntry] {
        navigator.results.compactMap { panelEntries.indices.contains($0) ? panelEntries[$0] : nil }
    }

    /// Searching and opening an icon only mean something while there are icons.
    private var hasIconKeys: Bool { isTrusted && !isPaused && !panelEntries.isEmpty }

    /// What Tab and the arrows move between, in panel order: what the panel shows and
    /// can press now.
    private var panelZones: [PanelNavigator.Zone] {
        var shown = PanelNavigator.Shown()
        shown.icons = hasIconKeys
        shown.resume = isPaused
        shown.chooseApps = showsChooseApps
        shown.capture = capture.isActive && !isBusy
        shown.vpn = vpn != nil && canOpenVPNApp && !isBusy
        shown.update = Updater.shared.available != nil
        shown.moveToApplications = canMoveToApplications
        shown.settings = showsSettings
        return PanelNavigator.zones(for: shown)
    }

    /// The settings' rows, by ID, in the order drawn: the apps (bundle IDs), then the
    /// tiles and the card under them (`OptionRow.rowID`).
    private var settingsRows: [String] {
        appEntries.map(\.bundleID)
            + OptionRow.allCases.filter { $0 != .loginApproval || loginItemNeedsApproval }.map(\.rowID)
    }

    /// Where in `settingsRows` rows sit side by side: the tiles right after the apps, and
    /// the buttons to System Settings at the end.
    private func settingsTiles(in rows: [String]) -> [Range<Int>] {
        assert(OptionRow.allCases.starts(with: OptionRow.tiles), "The tiles come first in OptionRow")
        assert(
            OptionRow.allCases.reversed().starts(with: OptionRow.systemSettings.reversed()),
            "The System Settings buttons come last in OptionRow")
        return [
            appEntries.count..<(appEntries.count + OptionRow.tiles.count),
            (rows.count - OptionRow.systemSettings.count)..<rows.count,
        ]
    }

    /// A key-down while the panel is open, already translated (`PanelKeyRoute`). Returns
    /// what the panel must do; `.ignored` lets the event go on to the system. Escape
    /// always closes.
    /// `isRepeat`: the key is held down (`PanelNavigator.handle`).
    func handlePanelKey(_ route: PanelKeyRoute, isRepeat: Bool = false) -> PanelNavigator.Effect {
        guard isReady else { return route == .key(.escape) ? .close : .ignored }
        updateNavigatorZones()
        if !hasIconKeys {
            // Without icons there is no search: only Tab, Escape, the arrows (which start
            // at the top) and the keys that work where Tab or the arrows went.
            switch route {
            case .key(.tab), .key(.backTab), .key(.escape), .key(.left), .key(.right), .key(.up), .key(.down): break
            case .key(.returnKey), .key(.text(" ")), .key(.moveItemUp), .key(.moveItemDown):
                if navigator.isOnIcons { return .ignored }
            default: return .ignored
            }
        }
        switch route {
        case .passThrough, .textInput:
            return .ignored
        case .openSearch:
            navigator.openSearch()
            return .handled
        case .paste:
            guard let text = NSPasteboard.general.string(forType: .string) else { return .handled }
            navigator.paste(text)
            return .handled
        case .key(let key):
            let effect = navigator.handle(key, isRepeat: isRepeat)
            switch effect {
            case .activate(.settings):
                showsSettings.toggle()
            case .activate(.resume):
                isPaused = false
            case .activate(.chooseApps):
                showsSettings = true
            case .activate(.moveToApplications):
                moveToApplications()
            case .activate(.settingsRows):
                if let id = navigator.rowID { pressSettingsRow(id) }
            case .moveRow(let row, let step):
                moveSettingsRow(row, by: step)
            default:
                return effect
            }
            return .handled
        }
    }

    /// Return or Space on a settings row: flips its switch, records the shortcut, or opens
    /// System Settings.
    private func pressSettingsRow(_ id: String) {
        switch OptionRow(rowID: id) {
        case .hideNewApps: hideNewApps.toggle()
        case .showsNotRunningApps: showsNotRunningApps.toggle()
        case .shortcut: isRecordingHotkey = true
        case .vpnStatus: showsVPNStatus.toggle()
        case .openAtLogin: if canHide { setOpensAtLogin(!opensAtLogin) }
        case .checksForUpdates: Updater.shared.checksAutomatically.toggle()
        case .loginApproval, .loginItemsSettings: LoginItem.openSystemSettings()
        case .menuBarSettings: openMenuBarSettings()
        case nil:
            guard appEntries.contains(where: { $0.bundleID == id }) else { return }
            setHidden(!hidden.contains(id), for: id)
        }
    }

    /// System Settings at Menu Bar, where macOS shows or hides its own items. Opening it
    /// makes no request.
    func openMenuBarSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// ⌥↑ ⌥↓ on an app: the same reordering as dragging. The apps come first in
    /// `settingsRows`, so `row` is also their index; the switches under them stay put.
    private func moveSettingsRow(_ row: Int, by step: Int) {
        let target = row + step
        guard appEntries.indices.contains(row), appEntries.indices.contains(target) else { return }
        // `moveApps` takes List's destination: the index before the move.
        // The choice is kept by bundle ID, so it moves with the row.
        moveApps(from: IndexSet(integer: row), to: step > 0 ? target + 1 : target)
    }

    private func updateNavigatorZones() {
        let rows = settingsRows
        navigator.setZones(panelZones, rows: rows, tiles: settingsTiles(in: rows))
    }

    /// Typing reaches the search: keys that may type go to the system's text input
    /// first (`StatusItemController.panelKey`), which hands back the text.
    var acceptsTyping: Bool { isReady && hasIconKeys }

    /// What an input method is composing, shown in the search field until it is done.
    func composeSearch(_ text: String) {
        // Dropping what was composed always goes through, so no underline stays behind.
        guard acceptsTyping || text.isEmpty else { return }
        updateNavigatorZones()
        navigator.setMarkedText(text)
    }

    /// An input method rewrote what was typed (holding a key to pick an accented letter).
    func replaceSearch(with text: String) {
        guard acceptsTyping else { return }
        updateNavigatorZones()
        navigator.setQuery(text)
    }

    /// Drops what an input method is composing, so it never comes back into a search
    /// that was cleared.
    @ObservationIgnored var discardComposition: (() -> Void)?

    /// The field's clear button.
    func clearSearch() {
        discardComposition?()
        navigator.clearSearch()
    }

    /// The panel opened: from the shortcut, the search field shows and the first icon is
    /// selected, so typing and Return both work at once.
    func panelOpened(fromKeyboard: Bool) {
        if fromKeyboard { navigator.openSearch() }
        // Before Accessibility is granted the panel shows the request instead of notes.
        notes.panelOpened(showsNotes: isReady)
    }

    /// The panel can show the icons and the notes under them.
    var isReady: Bool { isRestrictionAvailable && isTrusted }

    /// The panel closed: what it showed has been seen. Safe to call more than once.
    func panelClosed() {
        navigator.reset()
        notes.panelClosed()
        refusedHotkey = nil
    }

    /// Temporarily shows every icon. Not remembered across launches.
    var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            if isPaused {
                keeper.cancel()
                notes.everythingShown()
            }
            apply()
        }
    }

    /// The global shortcut that opens the panel, nil when none is set.
    private(set) var hotkey: KeyCombo?
    /// A new shortcut macOS just refused. It was an attempt, so it is said until the
    /// panel closes.
    private var refusedHotkey: KeyCombo?
    /// The saved shortcut isn't registered: macOS or another app holds it. Said for as
    /// long as that holds.
    private var isSavedHotkeyTaken = false
    /// Why the shortcut doesn't work; shown under the shortcut setting.
    var hotkeyProblem: String? {
        (refusedHotkey ?? (isSavedHotkeyTaken ? hotkey : nil)).map(Self.shortcutTaken)
    }

    /// Registers the saved shortcut again and remembers whether macOS took it.
    private func registerSavedHotkey() {
        isSavedHotkeyTaken = !HotkeyCenter.shared.register(hotkey)
    }
    /// While the settings record a new shortcut the current one is off, so pressing it
    /// again records it instead of closing the panel.
    var isRecordingHotkey = false {
        didSet {
            guard isRecordingHotkey != oldValue else { return }
            if isRecordingHotkey {
                refusedHotkey = nil
                isSavedHotkeyTaken = false
                HotkeyCenter.shared.unregister()
            } else {
                registerSavedHotkey()
            }
        }
    }

    let ownID: String
    /// Why this copy cannot hide, if it cannot (see `InstallLocation`).
    let installProblem: InstallLocation.Problem?
    /// Hiding is only safe when this process is the copy MenuBarAgent matches by bundle
    /// ID: otherwise our own icon would vanish with the others and leave no way back.
    var canHide: Bool { installProblem == nil }

    @ObservationIgnored private let prefs: Preferences
    @ObservationIgnored private let restriction = Restriction()
    @ObservationIgnored private let presser = ItemPresser()
    @ObservationIgnored private let scanQueue = DispatchQueue(label: "app.capybar.scan", qos: .userInitiated)
    @ObservationIgnored private var items: [MenuBarItem] = []
    /// Apps with an icon in the bar that the item scan did not find, typically folded
    /// behind macOS's overflow arrow.
    @ObservationIgnored private var unscannedOwners: Set<String> = []
    @ObservationIgnored private var revealed: Set<String> = []
    /// A revealed app whose icon did not fit: every other app's icon is hidden until its
    /// menu closes, so macOS has room to draw it.
    @ObservationIgnored private var roomFor: String?
    @ObservationIgnored private var runningObservation: NSKeyValueObservation?
    @ObservationIgnored private var lastRunning: Set<String> = []
    /// Never-seen apps waiting for their status-item check, with the time after which
    /// they are dropped.
    @ObservationIgnored private var autoHideCandidates: [String: ContinuousClock.Instant] = [:]
    /// In-memory copy of `prefs.known`; it is read on every apply.
    @ObservationIgnored private var known: Set<String> = []
    /// In-memory copy of `prefs.iconless`.
    @ObservationIgnored private var iconless: Set<String>
    /// Waits for a revealed app's icons; separate from `scanQueue` so a scan opened
    /// meanwhile does not queue behind it.
    @ObservationIgnored private let revealQueue = DispatchQueue(label: "app.capybar.reveal", qos: .userInitiated)
    @ObservationIgnored private var runningCheckScheduled = false
    /// When the user last clicked an icon in the panel.
    @ObservationIgnored private var lastClick = ContinuousClock.Instant.now
    @ObservationIgnored private var askedForAccessibility = false
    @ObservationIgnored private var trustObserver: NSObjectProtocol?
    @ObservationIgnored private var agentWatch = MenuBarAgentWatch(currentPID: nil)
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    /// Sends the restriction again after MenuBarAgent restarts, the Mac wakes, the
    /// session comes back or a send fails (see `RestrictionKeeper`).
    @ObservationIgnored private lazy var keeper = RestrictionKeeper(
        isWanted: { [weak self] in self?.wantsRestriction ?? false },
        resend: { [weak self] done in
            guard let self else { return done(false) }
            send(force: true) { failure in done(failure == nil) }
        })
    @ObservationIgnored private lazy var networkWatch = NetworkWatch { [weak self] snapshot in
        self?.networkChanged(snapshot)
    }
    @ObservationIgnored private lazy var captureWatch = CaptureWatch { [weak self] status in
        self?.setCapture(status)
    }
    /// Counts openings of the camera and microphone menu, so each one ends only its own lift.
    @ObservationIgnored private var captureOpenings = 0
    /// The lift the camera and microphone menu holds: which opening made it and its
    /// `clockLifts` count. Nil when none.
    @ObservationIgnored private var captureLift: (opening: Int, lift: Int)?
    /// Lets the clock open Notification Center, which macOS refuses while the restriction
    /// is held (see `ClockBridge`).
    @ObservationIgnored private lazy var clockBridge = ClockBridge(
        lift: { [weak self] in self?.liftForClock() ?? false },
        restore: { [weak self] in self?.endClockLift() })
    /// The lift the clock holds (a `clockLifts` count), nil when none. One clock session
    /// runs at a time.
    @ObservationIgnored private var clockLift: Int?
    /// Counts lifts, the clock's and the camera menu's, so a watchdog or a late restore
    /// only ends the lift it was set for.
    @ObservationIgnored private var clockLifts = 0
    /// The longest a lift may last whatever happens: the bridge itself hides again once
    /// Notification Center closes, or after `ClockEngine.closeTimeout`.
    static let clockLiftLimit: Duration = .seconds(max(ClockEngine.closeTimeout, CaptureControls.closeTimeout) + 60)

    var isRestrictionAvailable: Bool { restriction.isAvailable }

    /// With nothing chosen yet the cubby is empty, so the panel opens on the app list.
    var wantsSettingsOnOpen: Bool {
        isRestrictionAvailable && isTrusted && !isPaused && hidden.isEmpty
    }

    init(prefs: Preferences = Preferences()) {
        self.prefs = prefs
        isFirstRun = prefs.known.isEmpty
        hidden = prefs.hidden
        iconless = prefs.iconless
        appOrder = prefs.appOrder
        hideNewApps = prefs.hideNewApps
        showsNotRunningApps = prefs.showsNotRunningApps
        showsVPNStatus = prefs.showsVPNStatus
        hotkey = prefs.hotkey
        ownID = Bundle.main.bundleIdentifier ?? ""
        installProblem = Self.findInstallProblem(bundleID: ownID)
    }

    private static func findInstallProblem(bundleID: String) -> InstallLocation.Problem? {
        let own = Bundle.main.bundleURL
        func resolved() -> String? {
            guard !bundleID.isEmpty else { return nil }
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map(AppIdentity.canonicalPath)
        }
        var problem = InstallLocation.problem(bundlePath: AppIdentity.canonicalPath(own), resolvedPath: resolved())
        // Right after a move, LaunchServices may still point at the download's
        // translocated view or at the trashed copy: register this copy and look again.
        if case .otherCopy(let path) = problem, path.map(InstallLocation.isLeftover) ?? true {
            LSRegisterURL(own as CFURL, true)
            problem = InstallLocation.problem(bundlePath: AppIdentity.canonicalPath(own), resolvedPath: resolved())
        }
        return problem
    }

    /// Why hiding is off because of where CapyBar runs. Kept apart from `notes`, which
    /// go once seen, so it never goes away while it holds.
    var installMessage: String? {
        switch installProblem {
        case .outsideApplications:
            return String(localized: "To hide icons, CapyBar must run from the Applications folder.")
        case .otherCopy(let path?):
            let folder = FileManager.default.displayName(atPath: (path as NSString).deletingLastPathComponent)
            return String(
                localized:
                    "Another copy of CapyBar, in \(folder), stops this one from hiding icons. Move it to the Trash and open CapyBar again."
            )
        case .otherCopy(nil):
            return String(localized: "macOS doesn’t know this copy of CapyBar yet. Quit it and open it again.")
        case nil:
            return nil
        }
    }

    /// The panel offers the move a downloaded copy makes by itself at launch.
    var canMoveToApplications: Bool {
        installProblem == .outsideApplications && AppMover.canMove(bundleID: ownID) && !isMoving
    }

    // MARK: - Lifecycle

    func start() {
        // Safe mode: hold Option while launching to start with everything visible.
        if NSEvent.modifierFlags.contains(.option) { isPaused = true }
        // A copy outside /Applications is a build being tried out: don't make it a
        // login item.
        if canHide, !prefs.loginItemOffered {
            prefs.loginItemOffered = true
            setOpensAtLogin(true)
        } else {
            refreshLoginItem()
        }
        // Also while trusted: the clock's event tap must go the moment the grant does.
        watchForTrust()

        let running = runningBundleIDs
        // First launch: everything that runs now is "known" and stays visible.
        if prefs.known.isEmpty { prefs.known = running }
        known = prefs.known
        lastRunning = running
        agentWatch = MenuBarAgentWatch(currentPID: MenuBarAgentWatch.currentPID())

        // KVO on runningApplications, not didLaunchApplicationNotification: the
        // notification is not posted for LSUIElement apps, which most menu bar apps are.
        runningObservation = NSWorkspace.shared.observe(\.runningApplications, options: []) {
            @Sendable [weak self] _, _ in
            DispatchQueue.main.async { self?.scheduleRunningAppsCheck() }
        }
        watchSleepAndSessions()
        if showsVPNStatus { networkWatch.start() }
        // A shortcut another app took meanwhile is kept, so it works again once freed.
        if hotkey != nil { registerSavedHotkey() }
        // Apps launched at login before CapyBar and never seen: check them like new ones.
        considerNewApps(running.subtracting(known))
        apply()
        // After hiding: its first Core Audio and Core Media IO calls may take a moment at login.
        captureWatch.start()
    }

    /// The restriction lives in MenuBarAgent and may not outlast sleep or a switch to
    /// another user, so it is sent again when either ends. Microphone and camera listeners
    /// are added again then too, in case a change went by while devices came back.
    private func watchSleepAndSessions() {
        let center = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, RestrictionKeeper.Trigger)] = [
            (NSWorkspace.didWakeNotification, .woke),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionActivated),
        ]
        workspaceObservers = events.map { name, trigger in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.keeper.trigger(trigger)
                    self?.captureWatch.resync()
                }
            }
        }
    }

    /// The panel's button for a copy outside /Applications that did not move itself at
    /// launch. On success CapyBar quits and the moved copy starts.
    func moveToApplications() {
        guard canMoveToApplications else { return }
        isMoving = true
        if let failure = AppMover.moveAndRelaunch(bundleID: ownID) {
            isMoving = false
            notes.post(.general(failure.message))
        } else {
            NSApp.terminate(nil)
        }
    }

    /// Shown when the automatic move at launch did not work.
    func reportMoveFailure(_ text: String) {
        notes.post(.general(text))
    }

    func stop() {
        runningObservation?.invalidate()
        runningObservation = nil
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceObservers = []
        keeper.cancel()
        networkWatch.stop()
        captureWatch.stop()
        HotkeyCenter.shared.unregister()
        clockBridge.disarm()
        restriction.clear()
    }

    // MARK: - VPN

    private func networkChanged(_ snapshot: NetworkSnapshot) {
        guard showsVPNStatus else { return }
        setVPN(
            VPNStatus.evaluate(snapshot) { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil })
    }

    private func setVPN(_ status: VPNStatus?) {
        guard status != vpn else { return }
        if status?.isConnected != vpn?.isConnected {
            let state = status?.isConnected == true ? "connected" : "not connected"
            logger.info("VPN \(state, privacy: .public)")
        }
        vpn = status
        onVPNChange?()
    }

    /// The VPN's row in the panel can open the VPN app's menu.
    var canOpenVPNApp: Bool { vpn?.appBundleID != nil }

    /// Opens the VPN app's menu bar icon like any hidden one, whether CapyBar hides it or
    /// not; starts the app when it isn't running.
    func openVPNApp() {
        guard let bundleID = vpn?.appBundleID else { return }
        lastClick = .now
        if let entry = panelEntries.first(where: { $0.bundleID == bundleID && $0.isRunning }) {
            open(entry)
        } else if let item = items.first(where: { $0.bundleID == bundleID }),
            AppIdentity.isRunning(bundleID, pid: item.pid)
        {
            open(item)
        } else if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
            launch(bundleID)
        } else {
            reportFailure(
                .app(
                    bundleID: bundleID,
                    text: String(localized: "Couldn’t find the menu bar icon of \(Self.appName(bundleID)).")))
        }
    }

    // MARK: - Microphone and camera

    private func setCapture(_ status: CaptureStatus) {
        guard status != capture else { return }
        capture = status
        onCaptureChange?()
    }

    /// The camera and microphone row: opens macOS's own menu for them (preview, video
    /// effects, Mic Mode), which hiding keeps out of the menu bar. The panel is closed.
    func openCaptureControls() {
        guard capture.isActive, canReveal() else { return }
        lastClick = .now
        isBusy = true
        notes.clearReport()
        captureOpenings += 1
        let opening = captureOpenings
        CaptureControls.open(
            lift: { [weak self] in self?.liftForCapture(opening) ?? .nothingHeld },
            restore: { [weak self] in self?.endCaptureLift(opening) }
        ) { [weak self] outcome in
            guard let self else { return }
            isBusy = false
            switch outcome {
            case .opened: break
            case .pillMissing:
                reportFailure(
                    .general(String(localized: "Couldn’t open the camera and microphone menu: macOS didn’t show it.")))
            case .noResponse:
                reportFailure(.general(String(localized: "The camera and microphone menu didn’t open.")))
            }
        }
    }

    /// Called by `CaptureControls` while `isBusy`. Busy while an activation waits for
    /// MenuBarAgent, which `canReveal` causes when it ends a clock lift just before.
    private func liftForCapture(_ opening: Int) -> CaptureLift {
        guard isTrusted else { return .nothingHeld }
        guard restriction.suspend() else { return restriction.isWaiting ? .busy : .nothingHeld }
        logger.info("restriction lifted for the camera and microphone menu")
        captureLift = (opening, watchLift())
        return .lifted
    }

    /// The menu of `opening` closed: hides again, unless its lift already ended (a reveal,
    /// the watchdog) and another one, maybe a later opening's, is on now.
    private func endCaptureLift(_ opening: Int) {
        guard let held = captureLift, held.opening == opening else { return }
        captureLift = nil
        endLift(held.lift)
    }

    // MARK: - Shortcut

    /// Saves and registers a new shortcut; nil removes it. A combination macOS refuses
    /// is not saved, and the previous one stays.
    func setHotkey(_ combo: KeyCombo?) {
        isRecordingHotkey = false
        guard combo != hotkey else { return }
        if let combo, !HotkeyCenter.shared.register(combo) {
            refusedHotkey = combo
            registerSavedHotkey()
            return
        }
        if combo == nil { HotkeyCenter.shared.unregister() }
        refusedHotkey = nil
        isSavedHotkeyTaken = false
        hotkey = combo
        prefs.hotkey = combo
        onHotkeyChange?()
    }

    // MARK: - Running apps

    /// Launches come in bursts (a login, System Settings starting its helpers), so
    /// changes are coalesced before acting on them. Exception: a hidden app that just
    /// launched is handled at once, so its icon does not flash before the restriction
    /// catches it.
    private func scheduleRunningAppsCheck() {
        if agentWatch.observe(MenuBarAgentWatch.currentPID()) {
            logger.info("MenuBarAgent restarted \(LogEvent.agentRestarted.tag(), privacy: .public)")
            keeper.trigger(.agentRestarted)
        }
        if !hidden.isEmpty, !runningBundleIDs.subtracting(lastRunning).isDisjoint(with: hidden) {
            runningAppsChanged()
            return
        }
        guard !runningCheckScheduled else { return }
        runningCheckScheduled = true
        Task { [weak self] in
            try? await Task.sleep(for: Self.launchDebounce)
            guard let self else { return }
            runningCheckScheduled = false
            runningAppsChanged()
        }
    }

    private func runningAppsChanged() {
        let running = runningBundleIDs
        let launched = running.subtracting(lastRunning)
        let quit = lastRunning.subtracting(running)
        lastRunning = running
        if !quit.isEmpty { notes.appsQuit(quit) }
        if !launched.isEmpty {
            considerNewApps(launched)
            apply()
        } else if !quit.isEmpty {
            appTerminated()
        }
    }

    // MARK: - Permissions

    /// One window at a time: the first ask shows the system prompt (which itself offers
    /// to open System Settings and puts CapyBar into the list there); asking again, after
    /// the prompt was dismissed, opens System Settings directly.
    func askForAccessibility() {
        if askedForAccessibility {
            MenuBarScanner.openAccessibilitySettings()
        } else {
            askedForAccessibility = true
            MenuBarScanner.requestTrust()
        }
    }

    /// macOS posts this when the Accessibility list changes; event-driven, so no polling
    /// while the user is in System Settings.
    private func watchForTrust() {
        guard trustObserver == nil else { return }
        trustObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.trustMayHaveChanged()
                // AXIsProcessTrusted() can flip a moment after the notification.
                try? await Task.sleep(for: .milliseconds(500))
                self?.trustMayHaveChanged()
            }
        }
    }

    private func trustMayHaveChanged() {
        let trusted = MenuBarScanner.isTrusted
        guard trusted != isTrusted else { return }
        isTrusted = trusted
        // The clock's event tap needs Accessibility, and must not outlive it: a tap left
        // behind by a revoked grant can stall clicks.
        updateClockBridge()
        if trusted { onTrustGranted?() }
    }

    // MARK: - Open at Login

    func setOpensAtLogin(_ isOn: Bool) {
        if let error = LoginItem.set(isOn) {
            notes.post(.general("Couldn’t change Open at Login: \(error)"))
        }
        refreshLoginItem()
    }

    /// The user can change it in System Settings too, so it is re-read when the panel opens.
    func refreshLoginItem() {
        let status = LoginItem.status
        let isOn = status == .enabled || status == .requiresApproval
        if opensAtLogin != isOn { opensAtLogin = isOn }
        if loginItemNeedsApproval != (status == .requiresApproval) {
            loginItemNeedsApproval = status == .requiresApproval
        }
    }

    /// Quitting releases the restriction, so every icon comes back. Returns why it
    /// failed; on success CapyBar quits.
    func uninstall() async -> String? {
        // Uninstalling resets Accessibility; the clock's tap must not outlive it.
        clockBridge.disarm()
        if let failure = await Uninstaller.uninstall(bundleID: ownID, bundleURL: Bundle.main.bundleURL) {
            refreshLoginItem()
            return failure.message
        }
        NSApp.terminate(nil)
        return nil
    }

    // MARK: - Hiding

    /// Running apps that can own a status item. Background-only (`.prohibited`) apps
    /// cannot, and they come and go constantly, so they are left out entirely.
    var runningBundleIDs: Set<String> {
        Set(Self.statusCapableApps().compactMap(\.bundleIdentifier))
    }

    static func statusCapableApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited }
    }

    /// Recomputes the allowlist and hands it to MenuBarAgent (skipped when unchanged).
    /// The completion always runs, also when nothing needs hiding or the call fails.
    /// A refused restriction leaves every icon visible, so the keeper tries again.
    func apply(completion: (@MainActor () -> Void)? = nil) {
        send(force: false) { [weak self] failure in
            if case .rejected = failure { self?.keeper.trigger(.failed) }
            completion?()
        }
    }

    /// One attempt, without retries: `apply` and the keeper's resends both end here.
    /// The completion gets nil also when nothing needs hiding.
    private func send(force: Bool, completion: @escaping @MainActor (Restriction.Failure?) -> Void) {
        let running = runningBundleIDs
        guard wantsRestriction(running: running) else {
            clearRestriction()
            completion(nil)
            return
        }
        let allowed = Allowlist.compute(
            running: running, known: known, hidden: hidden, revealed: revealed, roomFor: roomFor,
            ownBundleID: ownID)
        restriction.apply(allowing: allowed, force: force) { [weak self] failure in
            self?.hidingProblem = failure.map(Self.describe)
            self?.updateClockBridge()
            completion(failure)
        }
    }

    /// Nothing to hide, so nothing refused either.
    private func clearRestriction() {
        restriction.clear()
        hidingProblem = nil
        updateClockBridge()
    }

    // MARK: - Clock

    /// Clicks are watched only while a restriction is held (or lifted for a click):
    /// without one the clock works by itself.
    private func updateClockBridge() {
        if isTrusted, restriction.allowed != nil || restriction.isSuspended {
            clockBridge.arm()
        } else {
            clockBridge.disarm()
        }
    }

    /// Not while an icon's menu is being opened: that reveal owns the restriction.
    private func liftForClock() -> Bool {
        guard isTrusted, !isBusy, restriction.suspend() else { return false }
        clockLift = watchLift()
        return true
    }

    /// The clock's session is over, or a click elsewhere ends it early: hides again,
    /// unless its lift already ended (a reveal) and another one is on now.
    private func endClockLift() {
        guard let lift = clockLift else { return }
        clockLift = nil
        endLift(lift)
    }

    /// Hides again if `lift` is still the newest lift.
    private func endLift(_ lift: Int) {
        guard lift == clockLifts else { return }
        restoreAfterLift()
    }

    /// Counts a new lift and makes sure it ends: the clock and the camera menu hide again
    /// by themselves, this is in case they don't. Returns the lift's count.
    private func watchLift() -> Int {
        clockLifts += 1
        let lift = clockLifts
        Task { [weak self] in
            try? await Task.sleep(for: Self.clockLiftLimit)
            guard let self, clockLifts == lift, restriction.isSuspended else { return }
            logger.error("lift outlasted its limit; hiding again")
            restoreAfterLift()
        }
        return lift
    }

    /// Ends a lift for the clock or the camera and microphone menu.
    private func restoreAfterLift() {
        guard restriction.isSuspended else { return }
        restriction.resume { [weak self] failure in
            guard let self else { return }
            hidingProblem = failure.map(Self.describe)
            if case .rejected = failure { keeper.trigger(.failed) }
            updateClockBridge()
        }
    }

    /// Something hidden is running and hiding is allowed right now.
    private var wantsRestriction: Bool { wantsRestriction(running: runningBundleIDs) }

    private func wantsRestriction(running: Set<String>) -> Bool {
        canHide && !isPaused
            && Allowlist.needsRestriction(
                running: running, hidden: hidden, revealed: revealed, roomFor: roomFor, ownBundleID: ownID)
    }

    func setHidden(_ isHidden: Bool, for bundleID: String) {
        guard bundleID != ownID, Preferences.isValidBundleID(bundleID) else { return }
        if isHidden {
            hidden.insert(bundleID)
        } else {
            hidden.remove(bundleID)
        }
        prefs.hidden = hidden
        // Hiding it again gives an app marked iconless another chance in the cubby.
        if iconless.remove(bundleID) != nil { prefs.iconless = iconless }
        notes.appToggled(bundleID)
        rebuildEntries()
        apply()
    }

    /// Records never-seen apps as known and, if the setting is on, schedules two one-shot
    /// checks: only an app that actually owns a status item goes into the cubby. A
    /// browser or editor without a menu bar icon is never hidden (and never makes us hold
    /// an assertion with its side effects).
    private func considerNewApps(_ bundleIDs: Set<String>) {
        let fresh = bundleIDs.subtracting(known)
        guard !fresh.isEmpty else { return }
        let candidates = fresh.filter {
            Allowlist.shouldAutoHide(bundleID: $0, known: known, hideNewApps: hideNewApps, ownBundleID: ownID)
        }
        known.formUnion(fresh)
        prefs.known = known
        guard isTrusted || MenuBarScanner.isTrusted, !candidates.isEmpty else { return }
        let expiry = ContinuousClock.now + Self.candidateLifetime
        for id in candidates { autoHideCandidates[id] = expiry }
        for delay in Self.newAppChecks {
            Task { [weak self] in
                try? await Task.sleep(for: delay)
                self?.checkAutoHideCandidates()
            }
        }
    }

    private func checkAutoHideCandidates() {
        let now = ContinuousClock.now
        autoHideCandidates = autoHideCandidates.filter { $0.value > now && !hidden.contains($0.key) }
        let candidates = Set(autoHideCandidates.keys)
        guard hideNewApps, !candidates.isEmpty else {
            autoHideCandidates.removeAll()
            return
        }
        let apps = Self.statusCapableApps().compactMap { app -> (pid: pid_t, bundleID: String)? in
            guard let id = app.bundleIdentifier, candidates.contains(id) else { return nil }
            return (app.processIdentifier, id)
        }
        scanQueue.async { [weak self] in
            let scan = MenuBarScanner.scan(apps)
            let owners = Set((scan?.items ?? []).map(\.bundleID)).union(scan?.folded ?? [])
            Task { @MainActor in self?.autoHide(owners) }
        }
    }

    private func autoHide(_ owners: Set<String>) {
        let toHide = owners.intersection(autoHideCandidates.keys).subtracting(hidden)
        for id in owners { autoHideCandidates[id] = nil }
        guard hideNewApps, !toHide.isEmpty else { return }
        hidden.formUnion(toHide)
        prefs.hidden = hidden
        notes.postNewlyHidden(Dictionary(uniqueKeysWithValues: toHide.map { ($0, Self.appName($0)) }))
        rebuildEntries()
        apply()
    }

    private func appTerminated() {
        // A quit app left in the allowlist is harmless, so only drop the assertion when
        // nothing hidden is running any more.
        let running = runningBundleIDs
        if !Allowlist.needsRestriction(
            running: running, hidden: hidden, revealed: revealed, roomFor: roomFor, ownBundleID: ownID)
        {
            clearRestriction()
        }
    }

    /// Reorders the settings list; the cubby follows the same order.
    func moveApps(from source: IndexSet, to destination: Int) {
        var listed = appEntries.map(\.bundleID)
        listed.move(fromOffsets: source, toOffset: destination)
        let listedSet = Set(listed)
        appOrder = listed + appOrder.filter { !listedSet.contains($0) }
        prefs.appOrder = appOrder
        rebuildEntries()
    }

    // MARK: - Scanning

    /// Reads every app's status items through Accessibility, off the main thread.
    func refreshItems() {
        refreshLoginItem()
        let trusted = MenuBarScanner.isTrusted
        if trusted != isTrusted { isTrusted = trusted }
        guard isTrusted, !isScanning else { return }
        isScanning = true
        let own = ownID
        let apps = Self.statusCapableApps().compactMap { app -> (pid: pid_t, bundleID: String)? in
            guard let id = app.bundleIdentifier, id != own, !Allowlist.isAppleProcess(id) else { return nil }
            return (app.processIdentifier, id)
        }
        scanQueue.async { [weak self] in
            let scan = MenuBarScanner.scan(apps)
            let found = scan?.items ?? []
            let folded = scan?.folded
            Task { @MainActor [weak self] in
                guard let self else { return }
                items = found
                let swept = Set(found.map(\.bundleID))
                // MenuBarAgent busy (applying an allowlist): keep the last answer rather
                // than dropping folded apps from the list until the next scan.
                unscannedOwners = (folded ?? unscannedOwners).subtracting(swept)
                isScanning = false
                let owners = swept.union(unscannedOwners)
                if !iconless.isDisjoint(with: owners) {
                    iconless.subtract(owners)
                    prefs.iconless = iconless
                }
                rebuildEntries()
            }
        }
    }

    private func rebuildEntries() {
        var info: [pid_t: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications { info[app.processIdentifier] = app }

        let ranks = Dictionary(appOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let rank = { (bundleID: String) in ranks[bundleID] ?? ranks.count }

        // Apps with status items (also those folded behind macOS's overflow arrow), plus
        // hidden running apps whose items we cannot see right now, plus hidden apps that
        // are not running: anything in the cubby can always be seen and taken out again.
        var entries: [String: AppEntry] = [:]
        let folded = info.values.compactMap { app in
            app.bundleIdentifier.flatMap { unscannedOwners.contains($0) ? ($0, app.processIdentifier) : nil }
        }
        let owners = items.map { ($0.bundleID, $0.pid) } + folded
        let hiddenRunning = info.values.compactMap { app in
            app.bundleIdentifier.flatMap { hidden.contains($0) ? ($0, app.processIdentifier) : nil }
        }
        for (bundleID, pid) in owners + hiddenRunning where entries[bundleID] == nil && bundleID != ownID {
            let app = info[pid]
            entries[bundleID] = AppEntry(
                bundleID: bundleID,
                name: app?.localizedName ?? bundleID,
                icon: app?.icon
            )
        }
        for bundleID in hidden where entries[bundleID] == nil && bundleID != ownID {
            entries[bundleID] = Self.notRunningEntry(bundleID)
        }
        appEntries = entries.values.sorted { lhs, rhs in
            let left = rank(lhs.bundleID)
            let right = rank(rhs.bundleID)
            if left != right { return left < right }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        // The offset keeps the sort stable, so several icons of one app stay in their
        // menu bar order; apps that are not running follow their settings order.
        var ranked: [(key: (Int, Int), entry: PanelEntry)] = items.enumerated()
            .filter { hidden.contains($0.element.bundleID) }
            .map { offset, item in
                let app = info[item.pid]
                let name = app?.localizedName ?? item.bundleID
                let title = item.label.map { $0 == name ? name : "\(name) — \($0)" } ?? name
                let entry = PanelEntry(bundleID: item.bundleID, item: item, title: title, icon: app?.icon)
                return ((rank(item.bundleID), offset), entry)
            }
        var listed = Set(items.map(\.bundleID))
        let scanned = listed
        let unscanned = Self.statusCapableApps()
            .filter { app in
                app.bundleIdentifier.map {
                    Allowlist.needsUnscannedEntry(
                        bundleID: $0, scanned: scanned, hidden: hidden, iconless: iconless, ownBundleID: ownID)
                } ?? false
            }
            .sorted { $0.processIdentifier < $1.processIdentifier }
        for (offset, app) in unscanned.enumerated() {
            guard let bundleID = app.bundleIdentifier, listed.insert(bundleID).inserted else { continue }
            let entry = PanelEntry(
                bundleID: bundleID, item: nil, pid: app.processIdentifier,
                title: app.localizedName ?? bundleID, icon: app.icon)
            ranked.append(((rank(bundleID), items.count + offset), entry))
        }
        if showsNotRunningApps {
            for (offset, app) in appEntries.enumerated() where !app.isRunning {
                let entry = PanelEntry(
                    bundleID: app.bundleID, item: nil, title: String(localized: "\(app.name) — not running"),
                    icon: app.icon)
                ranked.append(((rank(app.bundleID), items.count + offset), entry))
            }
        }
        panelEntries = ranked.sorted { $0.key < $1.key }.map(\.entry)
        navigator.update(titles: panelEntries.map(\.title))
    }

    /// Starts a hidden app that is not running; its icon then waits in the cubby.
    func launch(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            // Not brought back at once: the panel has only just closed and CapyBar may still
            // be active, which could close a panel shown now before it is seen.
            notes.post(.app(bundleID: bundleID, text: String(localized: "Couldn’t find \(bundleID).")))
            return
        }
        notes.clearReport()
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) {
            _, error in
            guard let error else { return }
            let text = error.localizedDescription
            Task { @MainActor [weak self] in
                self?.reportFailure(.app(bundleID: bundleID, text: String(localized: "Couldn’t open the app: \(text)")))
            }
        }
    }

    // MARK: - Opening a hidden item

    /// What a click on a panel entry does. `secondary` (a right click) asks for the
    /// item's right-click menu; an app not running just launches either way.
    func open(_ entry: PanelEntry, secondary: Bool = false) {
        lastClick = .now
        if let item = entry.item {
            open(item, secondary: secondary)
        } else if let pid = entry.pid {
            openUnscanned(bundleID: entry.bundleID, pid: pid, secondary: secondary)
        } else {
            launch(entry.bundleID)
        }
    }

    /// A hidden app whose icon was never laid out: reveal it, wait until its status
    /// items show up in Accessibility, then open the first one like any other item.
    private func openUnscanned(bundleID: String, pid: pid_t, secondary: Bool) {
        guard canReveal() else { return }
        // The entry may be older than the last quit; never read another process's items
        // under this app's name.
        guard AppIdentity.isRunning(bundleID, pid: pid) else {
            rebuildEntries()
            return
        }
        beginReveal(bundleID)
        apply { [weak self] in self?.waitForUnscanned(bundleID: bundleID, pid: pid, secondary: secondary) }
    }

    /// Waits until the revealed app's status items show up, then opens the first one. An
    /// icon macOS folded behind its overflow arrow gets one more try with room made.
    private func waitForUnscanned(bundleID: String, pid: pid_t, secondary: Bool) {
        let timeout = Self.revealTimeout
        revealQueue.async { [weak self] in
            let found = MenuBarScanner.waitForItems(pid: pid, bundleID: bundleID, timeout: timeout)
            // Read while still revealed: a hidden app has no place in the bar.
            let hasSlot = found.isEmpty && MenuBarScanner.hasSlot(pid: pid)
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let first = found.first, AppIdentity.isRunning(bundleID, pid: pid) else {
                    missedIcon(bundleID: bundleID, pid: pid, hasSlot: hasSlot, secondary: secondary)
                    return
                }
                // Now that the icons exist, the cubby lists them one by one.
                items.removeAll { $0.pid == pid }
                items.append(contentsOf: found)
                rebuildEntries()
                press(first, secondary: secondary)
            }
        }
    }

    /// A revealed app showed no status item. A Dock app (a browser, an editor) often has
    /// none at all, so it leaves the cubby. A menu-bar-only app exists for its icon, so it
    /// stays: this was more likely a slow app. A folded icon stays too, after one more try
    /// with every other icon hidden.
    private func missedIcon(bundleID: String, pid: pid_t, hasSlot: Bool, secondary: Bool) {
        guard let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier == bundleID else {
            endReveal(bundleID)
            rebuildEntries()
            return
        }
        let missing = Allowlist.missingIcon(isDockApp: app.activationPolicy == .regular, hasSlot: hasSlot)
        if Allowlist.makesRoom(for: missing, madeRoom: roomFor != nil) {
            roomFor = bundleID
            apply { [weak self] in self?.waitForUnscanned(bundleID: bundleID, pid: pid, secondary: secondary) }
            return
        }
        endReveal(bundleID)
        let name = Self.appName(bundleID)
        let text: String
        switch missing {
        case .folded:
            text = String(localized: "Couldn’t open the menu of \(name): not enough room in the menu bar.")
        case .none:
            iconless.insert(bundleID)
            prefs.iconless = iconless
            text = String(localized: "\(name) has no menu bar icon.")
        case .notFound:
            text = String(localized: "Couldn’t find the menu bar icon of \(name).")
        }
        reportFailure(.app(bundleID: bundleID, text: text))
        rebuildEntries()
    }

    /// Hides the app again and gives every other icon its place back.
    private func endReveal(_ bundleID: String) {
        revealed.remove(bundleID)
        roomFor = nil
        apply()
        isBusy = false
    }

    /// Reveals the item's app for a moment, opens its menu, hides it again once closed.
    func open(_ item: MenuBarItem, secondary: Bool = false) {
        guard canReveal() else { return }
        beginReveal(item.bundleID)
        apply { [weak self] in self?.press(item, secondary: secondary) }
    }

    /// Not while another reveal runs, and only with Accessibility.
    private func canReveal() -> Bool {
        guard !isBusy else { return false }
        // A reveal sent while lifted for the clock would wait for Notification Center.
        restoreAfterLift()
        guard isTrusted else {
            notes.post(.general(String(localized: "CapyBar needs Accessibility permission.")))
            return false
        }
        return true
    }

    private func beginReveal(_ bundleID: String) {
        isBusy = true
        notes.clearReport()
        revealed.insert(bundleID)
    }

    private func press(_ item: MenuBarItem, secondary: Bool) {
        presser.press(item, preferred: prefs.preferredMethod(for: item.bundleID), secondary: secondary) {
            [weak self] outcome in
            self?.finishOpen(item, outcome, secondary: secondary)
        }
    }

    /// An item that was not drawn gets one more try with every other icon hidden.
    private func finishOpen(_ item: MenuBarItem, _ outcome: PressOutcome, secondary: Bool) {
        let app = NSRunningApplication(processIdentifier: item.pid)
        let isSameApp = AppIdentity.isRunning(item.bundleID, pid: item.pid)
        let isResolvedCopy = AppIdentity.isResolvedCopy(bundleID: item.bundleID, at: app?.bundleURL)
        if Allowlist.makesRoom(
            after: outcome, isSameApp: isSameApp, isResolvedCopy: isResolvedCopy, madeRoom: roomFor != nil)
        {
            roomFor = item.bundleID
            apply { [weak self] in self?.press(item, secondary: secondary) }
            return
        }
        endReveal(item.bundleID)
        switch outcome {
        case .finished(let method):
            // A right click says nothing about how a left click opens this app.
            if !secondary { prefs.setPreferredMethod(method, for: item.bundleID) }
        case .notDrawn:
            let name = Self.appName(item.bundleID)
            let reason =
                if app != nil, !isResolvedCopy {
                    String(localized: "the app isn’t running from the Applications folder")
                } else {
                    String(localized: "not enough room in the menu bar")
                }
            reportFailure(
                .app(bundleID: item.bundleID, text: String(localized: "Couldn’t open the menu of \(name): \(reason).")))
        case .noResponse:
            reportFailure(
                .app(
                    bundleID: item.bundleID, text: String(localized: "\(Self.appName(item.bundleID)) isn’t responding.")
                ))
        }
    }

    /// Why a click in the panel failed. The click closed the panel, so soon after it the
    /// panel comes back to say why; later, the reason waits for the next opening.
    private func reportFailure(_ report: PanelNotes.Report) {
        notes.post(report)
        if ContinuousClock.now - lastClick < Self.failureReopenWindow { showPanel?() }
    }

    /// Name and icon from the app's bundle on disk; a deleted app shows its bundle ID.
    private static func notRunningEntry(_ bundleID: String) -> AppEntry {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return AppEntry(bundleID: bundleID, name: bundleID, icon: nil, isRunning: false)
        }
        let name = (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
        return AppEntry(
            bundleID: bundleID, name: name, icon: NSWorkspace.shared.icon(forFile: url.path), isRunning: false)
    }

    private static func appName(_ bundleID: String) -> String {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName ?? bundleID
    }

    private static func shortcutTaken(_ combo: KeyCombo) -> String {
        String(localized: "\(combo.displayString) is taken by macOS or another app. Choose another shortcut.")
    }

    private static func describe(_ failure: Restriction.Failure) -> String {
        switch failure {
        case .unavailable: String(localized: "This version of macOS isn’t supported.")
        case .rejected: String(localized: "Couldn’t hide icons.")
        }
    }
}
