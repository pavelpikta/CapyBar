import Foundation

/// Everything the keyboard does in the panel, as plain state: the view sends keys in and
/// acts on what comes back. Kept out of SwiftUI so every path can be tested.
///
/// The icons sit in a grid of `columns`; the selection moves with the arrow keys. Typing
/// (⌘F or the shortcut) opens the search field; the text filters the icons (`PanelSearch`)
/// and selects the best match. Return opens the selection. Escape clears the query first
/// and closes the panel second.
///
/// Tab and ⇧Tab move between the panel's zones (`Zone`), as in a browser: the icons, the
/// gear, the camera and microphone row, the VPN row, the update row and, while settings are open, their tabs and rows.
/// Return or Space presses the zone in focus. A held key presses only once.
public struct PanelNavigator: Equatable, Sendable {

    /// The parts of the panel Tab moves between, in panel order.
    public enum Zone: Equatable, Sendable {
        case icons, capture, vpn, update, settings
        /// The buttons that stand in for the icons or sit under them: Hide Again while
        /// paused, Choose Apps… while nothing is hidden, Move to Applications.
        case resume, chooseApps, moveToApplications
        /// Apps and Options: ← → switch.
        case settingsTabs
        /// The rows of the open settings tab: ↑ ↓ choose one, ⌥↑ ⌥↓ move it. The first
        /// `tileCount` of them sit side by side: ← → choose between those.
        case settingsRows
    }

    /// What the panel shows right now that Tab can reach.
    public struct Shown: Equatable, Sendable {
        public var icons = false
        public var resume = false
        public var chooseApps = false
        public var capture = false
        public var vpn = false
        public var update = false
        public var moveToApplications = false
        public var settings = false
        public var settingsRows = false
        public init() {}
    }

    /// The zones in panel order. The gear sits beside the icons (or what stands in for
    /// them), so it comes right after them, before the rows under them.
    public static func zones(for shown: Shown) -> [Zone] {
        let all: [(Bool, Zone)] = [
            (shown.icons, .icons), (shown.resume, .resume), (shown.chooseApps, .chooseApps),
            (true, .settings),
            (shown.capture, .capture), (shown.vpn, .vpn), (shown.update, .update),
            (shown.moveToApplications, .moveToApplications),
            (shown.settings, .settingsTabs), (shown.settings && shown.settingsRows, .settingsRows),
        ]
        return all.filter(\.0).map(\.1)
    }

    public enum Key: Equatable, Sendable {
        /// Printable text; anything else (control characters) is ignored.
        case text(String)
        case deleteBackward
        case left, right, up, down
        case returnKey
        case escape
        case tab
        /// ⇧Tab.
        case backTab
        /// ⌥↑ and ⌥↓.
        case moveItemUp, moveItemDown
    }

    public enum Effect: Equatable, Sendable {
        /// The key changed the state (or was deliberately swallowed).
        case handled
        /// Not ours: let the system have it.
        case ignored
        /// Open the icon at this index of the full, unfiltered list.
        case open(Int)
        /// Press the zone in focus (never `.icons`: those open with `open`). For
        /// `.settingsRows`, the row is `rowID`.
        case activate(Zone)
        /// ← or → on the settings tabs.
        case switchTab(by: Int)
        /// ⌥↑ or ⌥↓ on a settings row: move the row at this index of `rows` by `by`.
        case moveRow(Int, by: Int)
        case close
    }

    public static let maxQueryLength = 64

    /// The titles of every icon in the panel, in panel order.
    public private(set) var titles: [String]
    public private(set) var query = ""
    /// Indices into `titles` that match the query, best first: what the panel shows.
    public private(set) var results: [Int]
    /// Position in `results`; nil until the keyboard is used.
    public private(set) var selection: Int?
    /// The search field is showing (typing, ⌘F or the shortcut opened it), possibly still
    /// empty. Only closing the panel hides it, so the panel never jumps while searching.
    public private(set) var isSearchFieldOpen = false
    public var columns: Int
    /// The zones the panel shows right now; set with `setZones`.
    public private(set) var zones: [Zone] = [.icons]
    /// The zone Tab chose; nil until Tab is used, and then the keys go to the icons.
    public private(set) var focus: Zone?
    /// The IDs of the rows in `.settingsRows`, in order; set with `setZones`.
    public private(set) var rows: [String] = []
    /// How many of `rows`, from the first, sit side by side as tiles above the others.
    public private(set) var tileCount = 0
    /// The chosen settings row. Kept by ID, so a row added above it or a reorder never
    /// moves the choice to another row.
    public private(set) var rowID: String?
    /// Where the chosen row was, for the next arrow once that row is gone.
    private var lastRow = 0
    /// The tile ↓ left from, so ↑ from the row under the tiles goes back to it.
    private var lastTile = 0
    /// Focus left a zone that went away: the next Return or Space must not press
    /// something the user never chose.
    private var lostFocus = false

    public init(titles: [String] = [], columns: Int = 1) {
        self.titles = titles
        self.columns = max(1, columns)
        results = Array(titles.indices)
    }

    /// The full-list index of the selected icon.
    public var selectedIndex: Int? { selection.map { results[$0] } }

    public var isSearching: Bool { !query.isEmpty }

    /// The arrows, typing and Return work on the icons.
    public var isOnIcons: Bool { focus == nil || focus == .icons }

    /// The position of `rowID` in `rows`.
    public var row: Int? { rowID.flatMap { rows.firstIndex(of: $0) } }

    /// The panel's zones changed (a VPN connected, an update came, the icons went): a
    /// zone that left takes the focus with it, and a row that left takes the choice.
    /// `tileCount`: how many of the rows, from the first, sit side by side.
    public mutating func setZones(_ newZones: [Zone], rows newRows: [String] = [], tileCount newTileCount: Int = 0) {
        zones = newZones
        if let focus, !newZones.contains(focus) {
            self.focus = nil
            if focus != .icons { lostFocus = true }
        }
        rows = newRows
        tileCount = min(max(0, newTileCount), newRows.count)
        if lastTile >= tileCount { lastTile = 0 }
        if let row { lastRow = row } else { rowID = nil }
    }

    /// The settings switched tab: no row chosen, and the first arrow starts at the top.
    public mutating func clearRow() {
        rowID = nil
        lastRow = 0
        lastTile = 0
    }

    /// The panel's icons changed (an app quit, a scan finished): keep the query and,
    /// if it is still there, the selected icon.
    public mutating func update(titles newTitles: [String]) {
        let selectedTitle = selectedIndex.map { titles[$0] }
        titles = newTitles
        refilter(keeping: selectedTitle)
    }

    /// Back to the start, for a panel that closed.
    public mutating func reset() {
        query = ""
        selection = nil
        isSearchFieldOpen = false
        focus = nil
        lostFocus = false
        clearRow()
        results = Array(titles.indices)
    }

    /// ⌘F or the shortcut: show the search field without typing anything yet.
    public mutating func openSearch() {
        isSearchFieldOpen = true
        if !isOnIcons { focus = .icons }
        beginKeyboardUse()
    }

    /// Escape or the field's clear button: every icon is back, the selected one stays,
    /// and the field stays open for the next search.
    public mutating func clearSearch() {
        let selectedTitle = selectedIndex.map { titles[$0] }
        query = ""
        refilter(keeping: selectedTitle)
    }

    /// ⌘V: the pasted text is added to the query.
    public mutating func paste(_ text: String) {
        isSearchFieldOpen = true
        if !isOnIcons { focus = .icons }
        setQuery(query + text)
    }

    /// The panel opened from the keyboard: show where Return would go.
    public mutating func beginKeyboardUse() {
        if selection == nil, !results.isEmpty { selection = 0 }
    }

    /// Sets the query, keeping only printable text.
    public mutating func setQuery(_ text: String) {
        var clean = String(text.filter(Self.isPrintable).prefix(Self.maxQueryLength))
        if clean.allSatisfy(\.isWhitespace) { clean = "" }
        guard clean != query else { return }
        query = clean
        refilter(keeping: nil)
    }

    /// `isRepeat`: the key is held down. It still moves and types, but presses only once,
    /// so holding Space never flips a switch back and forth.
    public mutating func handle(_ key: Key, isRepeat: Bool = false) -> Effect {
        if lostFocus {
            lostFocus = false
            if key == .returnKey || key == .text(" ") { return .handled }
        }
        let effect = handleKey(key)
        switch effect {
        case .activate, .open: return isRepeat ? .handled : effect
        default: return effect
        }
    }

    private mutating func handleKey(_ key: Key) -> Effect {
        if let effect = handleOutsideIcons(key) { return effect }
        switch key {
        case .tab: return moveFocus(by: 1)
        case .backTab: return moveFocus(by: -1)
        case .moveItemUp, .moveItemDown: return .ignored
        case .text(let text):
            let printable = text.filter(Self.isPrintable)
            guard !printable.isEmpty else { return .ignored }
            // A leading space would only hide everything; ignore it like Spotlight does.
            guard !(query.isEmpty && printable.allSatisfy(\.isWhitespace)) else { return .handled }
            guard query.count + printable.count <= Self.maxQueryLength else { return .handled }
            query += printable
            isSearchFieldOpen = true
            refilter(keeping: nil)
            return .handled
        case .deleteBackward:
            guard !query.isEmpty else { return isSearchFieldOpen ? .handled : .ignored }
            query.removeLast()
            refilter(keeping: nil)
            return .handled
        case .left: return move(by: -1)
        case .right: return move(by: 1)
        case .up: return move(by: -columns)
        case .down: return move(by: columns)
        case .returnKey:
            guard !results.isEmpty else { return .handled }
            return .open(results[selection ?? 0])
        case .escape:
            guard isSearching else { return .close }
            clearSearch()
            return .handled
        }
    }

    /// Keys while Tab has put the focus outside the icons: Return and Space press it,
    /// arrows work in settings and stay put elsewhere, typing goes back to the icons and
    /// searches. Nil: handle as usual.
    private mutating func handleOutsideIcons(_ key: Key) -> Effect? {
        guard let focus, focus != .icons else { return nil }
        switch (focus, key) {
        case (_, .returnKey), (_, .text(" ")): return .activate(focus)
        case (.settingsTabs, .left): return .switchTab(by: -1)
        case (.settingsTabs, .right): return .switchTab(by: 1)
        case (.settingsRows, .up), (.settingsRows, .down), (.settingsRows, .left), (.settingsRows, .right):
            guard !rows.isEmpty else { return .handled }
            // The first arrow only shows where the choice is.
            guard let row else {
                chooseRow(lastRow)
                return .handled
            }
            if let next = nextRow(from: row, for: key) { chooseRow(next) }
            return .handled
        case (.settingsRows, .moveItemUp), (.settingsRows, .moveItemDown):
            guard let row else { return .handled }
            return .moveRow(row, by: key == .moveItemUp ? -1 : 1)
        case (_, .left), (_, .right), (_, .up), (_, .down), (_, .moveItemUp), (_, .moveItemDown):
            return .handled
        case (_, .text), (_, .deleteBackward): self.focus = .icons
        case (_, .tab), (_, .backTab), (_, .escape): break
        }
        return nil
    }

    /// Steps through `zones` and wraps around. From no focus, Tab starts at the first
    /// zone and ⇧Tab at the last; arriving at the icons selects one. An icon already
    /// selected (the shortcut, an arrow, a search) counts as being on the icons, so Tab
    /// never stops on what is already chosen.
    private mutating func moveFocus(by step: Int) -> Effect {
        guard !zones.isEmpty else { return .handled }
        let current = focus ?? (selection != nil ? .icons : nil)
        let next: Zone
        if let current, let current = zones.firstIndex(of: current) {
            next = zones[(current + step + zones.count) % zones.count]
        } else {
            next = step > 0 ? zones[0] : zones[zones.count - 1]
        }
        focus = next
        if next == .icons { beginKeyboardUse() }
        if next == .settingsRows, row == nil, !rows.isEmpty { chooseRow(lastRow) }
        return .handled
    }

    private mutating func chooseRow(_ index: Int) {
        let index = min(max(0, index), rows.count - 1)
        rowID = rows[index]
        lastRow = index
        if index < tileCount { lastTile = index }
    }

    /// Where an arrow goes from `row`, by where things are drawn; nil: it stays. On the
    /// tiles ← → step between them and ↓ goes to the first row under them. Under them
    /// ↑ ↓ step a row, and ↑ from the first row goes back to the tile ↓ left. ← → do
    /// nothing there, as in a list.
    private func nextRow(from row: Int, for key: Key) -> Int? {
        let isTile = row < tileCount
        switch key {
        case .left: return isTile && row > 0 ? row - 1 : nil
        case .right: return isTile && row + 1 < tileCount ? row + 1 : nil
        case .up:
            if isTile { return nil }
            return row == tileCount && tileCount > 0 ? lastTile : row - 1
        case .down:
            if isTile { return tileCount < rows.count ? tileCount : nil }
            return row + 1
        default: return nil
        }
    }

    private static func isPrintable(_ character: Character) -> Bool {
        !character.isNewline && !character.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// Left and right step through the icons and wrap around; up and down move a whole
    /// row and stop at the edges, like any grid.
    private mutating func move(by step: Int) -> Effect {
        guard !results.isEmpty else { return .handled }
        guard let current = selection else {
            selection = step < 0 ? results.count - 1 : 0
            return .handled
        }
        if abs(step) == 1 {
            selection = (current + step + results.count) % results.count
        } else {
            let target = current + step
            // Down from the row above a short last row lands on its last icon.
            if target >= results.count {
                let lastRowStart = (results.count - 1) / columns * columns
                if current < lastRowStart { selection = results.count - 1 }
            } else if target >= 0 {
                selection = target
            }
        }
        return .handled
    }

    private mutating func refilter(keeping title: String?) {
        results = PanelSearch.matches(query, in: titles)
        if let title, let position = results.firstIndex(where: { titles[$0] == title }) {
            selection = position
        } else if isSearching {
            selection = results.isEmpty ? nil : 0  // the best match is what Return opens
        } else {
            selection = selection.flatMap { $0 < results.count ? $0 : (results.isEmpty ? nil : results.count - 1) }
        }
    }
}

/// What a key-down means while the panel is open. Kept apart from AppKit so it can be
/// tested: the app passes the event's key code, characters and modifiers.
public enum PanelKeyRoute: Equatable, Sendable {
    /// For `PanelNavigator.handle`.
    case key(PanelNavigator.Key)
    /// ⌘F.
    case openSearch
    /// ⌘V.
    case paste
    /// Not the panel's: menus, other shortcuts, keys with no meaning here.
    case passThrough

    /// Key codes are layout-independent, so ⌘F works with any keyboard layout.
    public init(keyCode: UInt16, characters: String, modifiers: KeyCombo.Modifiers) {
        if modifiers.contains(.command) {
            switch keyCode {
            case 3 where modifiers == [.command]: self = .openSearch
            case 9 where modifiers == [.command]: self = .paste
            default: self = .passThrough
            }
            return
        }
        if modifiers == [.option] {
            switch keyCode {
            case KeyCombo.KeyCode.upArrow: self = .key(.moveItemUp)
            case KeyCombo.KeyCode.downArrow: self = .key(.moveItemDown)
            default: self = .passThrough
            }
            return
        }
        // ⌃ and ⌥ combinations type symbols or belong to other shortcuts.
        guard modifiers.isDisjoint(with: [.control, .option]) else {
            self = .passThrough
            return
        }
        typealias Code = KeyCombo.KeyCode
        switch keyCode {
        case Code.upArrow: self = .key(.up)
        case Code.downArrow: self = .key(.down)
        case Code.leftArrow: self = .key(.left)
        case Code.rightArrow: self = .key(.right)
        case Code.returnKey, Code.keypadEnter: self = .key(.returnKey)
        case Code.escape: self = .key(.escape)
        case Code.delete: self = .key(.deleteBackward)
        case Code.tab: self = .key(modifiers.contains(.shift) ? .backTab : .tab)
        // Forward delete, Home/End, Page Up/Down, Help, F-keys: nothing here.
        case Code.forwardDelete, 115, 119, 116, 121, 114: self = .passThrough
        case _ where KeyCombo.functionKeys.contains(keyCode): self = .passThrough
        default:
            // Function-key characters (arrows on other keyboards and the like) are in
            // Unicode's private-use area: not text.
            let isText =
                !characters.isEmpty && !characters.unicodeScalars.contains { (0xF700...0xF8FF).contains($0.value) }
            self = isText ? .key(.text(characters)) : .passThrough
        }
    }
}

/// The panel's sizes, in points. The view draws the icon grid with them and the arrow
/// keys step through it by `columns`, so the two only agree while both use these.
public enum PanelMetrics {
    public static let width: CGFloat = 300
    /// Inset on every side of the panel's content.
    public static let padding: CGFloat = 12
    public static let icon: CGFloat = 24
    /// Around each icon, inside its highlight plate.
    public static let iconPadding: CGFloat = 4
    /// Between icons, across and down.
    public static let spacing: CGFloat = 4
    /// The gear beside the icons, and the gap before it.
    public static let gearWidth: CGFloat = 20
    public static let gearSpacing: CGFloat = 8

    /// One icon with its padding; also the height of the gear's row.
    public static var cell: CGFloat { icon + 2 * iconPadding }
    /// What the icons get of a row: the panel less its insets and the gear.
    public static var gridWidth: CGFloat { width - 2 * padding - gearWidth - gearSpacing }
    /// Icons a row.
    public static var columns: Int {
        GridLayout.columns(width: Double(gridWidth), cell: Double(cell), spacing: Double(spacing))
    }
}

/// How many fixed-size cells fit in a row.
public enum GridLayout {
    public static func columns(width: Double, cell: Double, spacing: Double) -> Int {
        guard cell > 0, width >= cell else { return 1 }
        return max(1, Int(((width + spacing) / (cell + spacing)).rounded(.down)))
    }
}
