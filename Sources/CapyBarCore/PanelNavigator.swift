import Foundation

/// Everything the keyboard does in the panel, as plain state: the view sends keys in and
/// acts on what comes back. Kept out of SwiftUI so every path can be tested.
///
/// The icons sit in a grid of `columns`; the selection moves with the arrow keys. Typing
/// (⌘F or the shortcut) opens the search field; the text filters the icons (`PanelSearch`)
/// and selects the best match. Return opens the selection. Escape clears the query first
/// and closes the panel second.
///
/// The arrows go on past the icons, as in a menu: the gear sits after the first row of
/// icons, ↓ from the last row goes to the rows under them (camera and microphone, VPN,
/// update) and, while settings are open, on into their rows; ↑ comes back. Tab and ⇧Tab
/// jump between the same zones (`Zone`), as in a browser.
/// Return or Space presses the zone in focus. A held key presses only once.
public struct PanelNavigator: Equatable, Sendable {

    /// The parts of the panel Tab and the arrows move between, in panel order. Settings
    /// stay last; a zone beside the gear must also be left out of `lowerZones`.
    public enum Zone: Equatable, Sendable {
        case icons, capture, vpn, update, settings
        /// The buttons that stand in for the icons or sit under them: Hide Again while
        /// paused, Choose Apps… while nothing is hidden, Move to Applications.
        case resume, chooseApps, moveToApplications
        /// The rows of the open settings: ↑ ↓ choose one, ⌥↑ ⌥↓ move it. The rows in
        /// each of `tileRows` sit side by side: ← → choose between those.
        case settingsRows
    }

    /// What the panel shows right now that the keyboard can reach.
    public struct Shown: Equatable, Sendable {
        public var icons = false
        public var resume = false
        public var chooseApps = false
        public var capture = false
        public var vpn = false
        public var update = false
        public var moveToApplications = false
        /// Settings are open. They always have rows: their own switches.
        public var settings = false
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
            (shown.settings, .settingsRows),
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
        /// ⌥↑ or ⌥↓ on a settings row: move the row at this index of `rows` by `by`.
        case moveRow(Int, by: Int)
        case close
    }

    public static let maxQueryLength = 64

    /// The titles of every icon in the panel, in panel order.
    public private(set) var titles: [String]
    public private(set) var query = ""
    /// What an input method is still composing (Japanese kana before conversion, a Korean
    /// syllable, a dead key's accent): shown after the query, underlined, and not yet
    /// searched for. Empty the rest of the time.
    public private(set) var markedText = ""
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
    /// The zone Tab or an arrow chose; nil until then, and the keys go to the icons.
    public private(set) var focus: Zone?
    /// The IDs of the rows in `.settingsRows`, in order; set with `setZones`.
    public private(set) var rows: [String] = []
    /// The rows of tiles, top to bottom: each the positions in `rows` that sit side by
    /// side, between the rows above and under them.
    public private(set) var tileRows: [Range<Int>] = []
    /// The chosen settings row. Kept by ID, so a row added above it or a reorder never
    /// moves the choice to another row.
    public private(set) var rowID: String?
    /// Where the chosen row was, for the next arrow once that row is gone.
    private var lastRow = 0
    /// For each of `tileRows`, the tile an arrow left that row from, counted from its
    /// first tile, so coming back from above or under it lands on it again.
    private var lastTiles: [Int] = []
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

    /// The rest of the selected icon's title after the query, shown in grey after the
    /// caret: what Return opens. Only while the keys work on the icons, and only when that
    /// title starts with the query. Shown the way Tab writes it (`fieldText`).
    public var completion: String? {
        guard isSearching, markedText.isEmpty, isOnIcons, let index = selectedIndex,
            let rest = PanelSearch.completion(of: query, in: titles[index]).map(Self.fieldText),
            !rest.isEmpty
        else { return nil }
        return rest
    }

    /// The arrows, typing and Return work on the icons.
    public var isOnIcons: Bool { focus == nil || focus == .icons }

    /// The position of `rowID` in `rows`.
    public var row: Int? { rowID.flatMap { rows.firstIndex(of: $0) } }

    /// The panel's zones changed (a VPN connected, an update came, the icons went): a
    /// zone that left takes the focus with it, and a row that left takes the choice.
    /// `tiles`: the rows of tiles, top to bottom, each the positions in `rows` that sit
    /// side by side.
    public mutating func setZones(_ newZones: [Zone], rows newRows: [String] = [], tiles newTiles: [Range<Int>] = []) {
        zones = newZones
        if let focus, !newZones.contains(focus) {
            self.focus = nil
            if focus != .icons { lostFocus = true }
        }
        rows = newRows
        tileRows = newTiles.map { $0.clamped(to: 0..<newRows.count) }.filter { !$0.isEmpty }
        lastTiles = tileRows.indices.map { index in
            lastTiles.indices.contains(index) && lastTiles[index] < tileRows[index].count ? lastTiles[index] : 0
        }
        if let row { lastRow = row } else { rowID = nil }
    }

    /// No row chosen, and the first arrow starts at the top.
    private mutating func clearRow() {
        rowID = nil
        lastRow = 0
        lastTiles = lastTiles.map { _ in 0 }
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
        markedText = ""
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
        markedText = ""
        refilter(keeping: selectedTitle)
    }

    /// An input method started, changed or dropped what it is composing. Composing types
    /// into the search like a key does: the field opens and the keys go to the icons.
    public mutating func setMarkedText(_ text: String) {
        markedText = Self.fieldText(text)
        guard !markedText.isEmpty else { return }
        isSearchFieldOpen = true
        if !isOnIcons { focus = .icons }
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

    /// Sets the query, keeping only printable text: an input method that rewrites what
    /// was typed (holding a key to pick an accented letter) or a paste.
    public mutating func setQuery(_ text: String) {
        var clean = String(text.filter(Self.isPrintable).prefix(Self.maxQueryLength))
        if clean.allSatisfy(\.isWhitespace) { clean = "" }
        if !clean.isEmpty {
            isSearchFieldOpen = true
            if !isOnIcons { focus = .icons }
        }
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
        case .tab:
            // The grey rest first, as in Terminal: the next Tab moves on. The field then
            // holds the name as the icon spells it, whole even past `maxQueryLength`, so
            // nothing is left in grey and the next Tab never gets stuck filling.
            guard completion != nil, let index = selectedIndex else { return moveFocus(by: 1) }
            let name = Self.fieldText(titles[index].drop { $0.isWhitespace })
            guard name != query else { return moveFocus(by: 1) }
            query = name
            refilter(keeping: titles[index])
            return .handled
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
        case .left, .right, .up, .down: return moveOnIcons(key)
        case .returnKey:
            guard !results.isEmpty else { return .handled }
            return .open(results[selection ?? 0])
        case .escape:
            guard isSearching else { return .close }
            clearSearch()
            return .handled
        }
    }

    /// Keys while the focus is outside the icons: Return and Space press it, the arrows
    /// move on through the panel (and through the rows in settings), typing goes back
    /// to the icons and searches. Nil: handle as usual.
    private mutating func handleOutsideIcons(_ key: Key) -> Effect? {
        guard let focus, focus != .icons else { return nil }
        switch (focus, key) {
        case (_, .returnKey), (_, .text(" ")): return .activate(focus)
        case (.settingsRows, .up), (.settingsRows, .down), (.settingsRows, .left), (.settingsRows, .right):
            guard !rows.isEmpty else { return .handled }
            // The first arrow only shows where the choice is.
            guard let row else {
                chooseRow(lastRow)
                return .handled
            }
            if let next = nextRow(from: row, for: key) {
                chooseRow(next)
            } else if key == .up {
                // Nothing above in settings: back to the rows over them.
                return moveAmongLowerZones(from: focus, by: -1)
            }
            return .handled
        case (.settingsRows, .moveItemUp), (.settingsRows, .moveItemDown):
            guard let row else { return .handled }
            return .moveRow(row, by: key == .moveItemUp ? -1 : 1)
        case (.settings, .left), (.settings, .right): return stepFromGear(by: key == .left ? -1 : 1)
        case (.resume, .left), (.resume, .right), (.chooseApps, .left), (.chooseApps, .right):
            if zones.contains(.settings) { self.focus = .settings }
            return .handled
        case (.settings, .down), (.resume, .down), (.chooseApps, .down): return enterLowerZones()
        case (_, .up): return moveAmongLowerZones(from: focus, by: -1)
        case (_, .down): return moveAmongLowerZones(from: focus, by: 1)
        case (_, .left), (_, .right), (_, .moveItemUp), (_, .moveItemDown):
            return .handled
        case (_, .text), (_, .deleteBackward): self.focus = .icons
        case (_, .tab), (_, .backTab), (_, .escape): break
        }
        return nil
    }

    /// Steps through `zones` and wraps around. From no focus, Tab starts at the first
    /// zone and ⇧Tab at the last; arriving at the icons selects one. An icon already
    /// selected (the shortcut, an arrow, a search) counts as being on the icons, so Tab
    /// never stops on what is already chosen. In settings Tab stops at each part
    /// (`rowParts`) before going on, as in a form.
    private mutating func moveFocus(by step: Int) -> Effect {
        guard !zones.isEmpty else { return .handled }
        let parts = rowParts
        if focus == .settingsRows, let row, let part = parts.firstIndex(where: { $0.contains(row) }),
            parts.indices.contains(part + step)
        {
            choose(part: parts[part + step])
            return .handled
        }
        let current = focus ?? (selection != nil ? .icons : nil)
        let next: Zone
        if let current, let current = zones.firstIndex(of: current) {
            next = zones[(current + step + zones.count) % zones.count]
        } else {
            next = step > 0 ? zones[0] : zones[zones.count - 1]
        }
        focus = next
        if next == .icons { beginKeyboardUse() }
        // Arriving in settings: their first part with Tab, their last with ⇧Tab.
        if next == .settingsRows, let part = step > 0 ? parts.first : parts.last { choose(part: part) }
        return .handled
    }

    /// The parts of settings Tab stops at, top to bottom: each row of tiles, and the
    /// rows between them, above them and under them. Empty ones are left out.
    private var rowParts: [Range<Int>] {
        var parts: [Range<Int>] = []
        var start = 0
        for tiles in tileRows {
            parts += [start..<max(start, tiles.lowerBound), tiles]
            start = tiles.upperBound
        }
        parts.append(start..<max(start, rows.count))
        return parts.filter { !$0.isEmpty }
    }

    /// Which of `tileRows` holds the row at `index`; nil when it is not a tile.
    private func tileRow(of index: Int) -> Int? {
        tileRows.firstIndex { $0.contains(index) }
    }

    /// Where arriving at the row at `index` lands: on a row of tiles, the tile the arrows
    /// last left there.
    private func landing(at index: Int) -> Int {
        guard let tileRow = tileRow(of: index) else { return index }
        return tileRows[tileRow].lowerBound + lastTiles[tileRow]
    }

    /// The first row of a part; for a row of tiles, the one the arrows last left.
    private mutating func choose(part: Range<Int>) {
        chooseRow(landing(at: part.lowerBound))
    }

    private mutating func chooseRow(_ index: Int) {
        let index = min(max(0, index), rows.count - 1)
        rowID = rows[index]
        lastRow = index
        if let tileRow = tileRow(of: index) { lastTiles[tileRow] = index - tileRows[tileRow].lowerBound }
    }

    /// Where an arrow goes from `row`, by where things are drawn; nil: it stays. On a row
    /// of tiles ← → step between them, ↑ goes to what is above the row and ↓ to what is
    /// under it. Elsewhere ↑ ↓ step a row. Arriving at a row of tiles lands on the one
    /// the arrows last left there. ← → do nothing off the tiles, as in a list.
    private func nextRow(from row: Int, for key: Key) -> Int? {
        // What the row is drawn in: its row of tiles, or just itself.
        let line = tileRow(of: row).map { tileRows[$0] } ?? row..<(row + 1)
        switch key {
        case .left: return row > line.lowerBound ? row - 1 : nil
        case .right: return row + 1 < line.upperBound ? row + 1 : nil
        case .up: return line.lowerBound > 0 ? landing(at: line.lowerBound - 1) : nil
        case .down: return line.upperBound < rows.count ? landing(at: line.upperBound) : nil
        default: return nil
        }
    }

    /// A name as the search field shows it: a line break or tab becomes a space, so the
    /// words stay apart and still match; other control characters are left out.
    private static func fieldText(_ text: some StringProtocol) -> String {
        String(text.compactMap { isPrintable($0) ? $0 : ($0.isWhitespace ? " " : nil) })
    }

    /// Control characters are left out, and so are invisible marks on their own (a
    /// direction mark). Joiners inside a letter or an emoji stay: 👩‍💻 and Persian words
    /// with a zero-width non-joiner keep them.
    private static func isPrintable(_ character: Character) -> Bool {
        guard !character.isNewline else { return false }
        let categories = character.unicodeScalars.map(\.properties.generalCategory)
        return !categories.contains(.control) && !categories.allSatisfy { $0 == .format }
    }

    /// The zones drawn under the top row (the icons, or a button in their place, and the
    /// gear beside them), top to bottom.
    private var lowerZones: [Zone] {
        zones.filter { ![.icons, .resume, .chooseApps, .settings].contains($0) }
    }

    /// Where ↑ from under the top row lands: the icons while any match, otherwise the
    /// button in their place, otherwise the gear.
    private var topZone: Zone? {
        if zones.contains(.icons), !results.isEmpty { return .icons }
        return zones.first { $0 == .resume || $0 == .chooseApps } ?? zones.first { $0 == .settings }
    }

    private var lastRowStart: Int { (results.count - 1) / columns * columns }

    /// ← and → read the icons as one line, row by row, with the gear after the first row,
    /// and wrap around. ↑ and ↓ move a whole row; ↓ from the last row goes on to the rows
    /// under the icons, ↑ from the first stays.
    private mutating func moveOnIcons(_ key: Key) -> Effect {
        guard zones.contains(.icons) else {
            // No icons (paused, nothing hidden yet): the first arrow starts at the top.
            focus = topZone ?? zones.first
            return .handled
        }
        guard !results.isEmpty else {
            // Nothing matches the search: the arrows go on to what is still there.
            switch key {
            case .down: return enterLowerZones()
            case .left, .right: if zones.contains(.settings) { focus = .settings }
            default: break
            }
            return .handled
        }
        guard let current = selection else {
            selection = key == .left || key == .up ? results.count - 1 : 0
            return .handled
        }
        switch key {
        case .left, .right:
            // In the line the gear stands at `gearPosition`, so icons after it count one more.
            let position = gearPosition.map { current < $0 ? current : current + 1 } ?? current
            stepInLine(from: position, by: key == .left ? -1 : 1)
        case .up:
            if current >= columns { selection = current - columns }
        case .down:
            if current + columns < results.count {
                selection = current + columns
            } else if current < lastRowStart {
                // Down from the row above a short last row lands on its last icon.
                selection = results.count - 1
            } else {
                return enterLowerZones()
            }
        default: break
        }
        return .handled
    }

    /// Where the gear stands in the line ← → read: after the first row. Nil without it.
    private var gearPosition: Int? {
        zones.contains(.settings) ? min(columns, results.count) : nil
    }

    /// One step along the line of icons and the gear, wrapping around. `position`
    /// counts the gear.
    private mutating func stepInLine(from position: Int, by step: Int) {
        let gear = gearPosition
        let count = results.count + (gear == nil ? 0 : 1)
        let next = (position + step + count) % count
        if next == gear {
            focus = .settings
            return
        }
        if focus == .settings { focus = .icons }
        selection = gear.map { next > $0 ? next - 1 : next } ?? next
    }

    /// ← → on the gear: on along the line of icons; without icons, to the button in
    /// their place.
    private mutating func stepFromGear(by step: Int) -> Effect {
        if let gear = gearPosition, zones.contains(.icons), !results.isEmpty {
            stepInLine(from: gear, by: step)
        } else if let lead = zones.first(where: { $0 == .resume || $0 == .chooseApps }) {
            focus = lead
        }
        return .handled
    }

    /// ↓ from the top row: the first zone under it, if there is one.
    private mutating func enterLowerZones() -> Effect {
        guard let first = lowerZones.first else { return .handled }
        enter(first)
        return .handled
    }

    /// ↑ or ↓ from a zone under the top row: the next one that way. Above the first comes
    /// the top row (`topZone`), where the selected icon takes it.
    private mutating func moveAmongLowerZones(from zone: Zone, by step: Int) -> Effect {
        let lower = lowerZones
        guard let index = lower.firstIndex(of: zone) else { return .handled }
        let target = index + step
        if lower.indices.contains(target) {
            enter(lower[target])
        } else if target < 0, let top = topZone {
            focus = top
            if top == .icons, selection == nil { selection = lastRowStart }
        }
        return .handled
    }

    /// Arriving at a zone with an arrow. Settings come last, so an arrow only ever
    /// enters them from above: at their first row, or at the tile the arrows last left
    /// when a row of tiles comes first.
    private mutating func enter(_ zone: Zone) {
        focus = zone
        guard zone == .settingsRows, !rows.isEmpty else { return }
        chooseRow(landing(at: 0))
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
    /// A key that may type, but whose text only the system's text input can tell: a
    /// dead key (´ then e is é) and ⌥ with a letter (ą on a Polish keyboard). Plain
    /// letters are `.key(.text)`; both go through the text input, so input methods
    /// (Japanese, Chinese, Korean) can compose.
    case textInput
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
            case KeyCombo.KeyCode.upArrow:
                self = .key(.moveItemUp)
                return
            case KeyCombo.KeyCode.downArrow:
                self = .key(.moveItemDown)
                return
            default: break
            }
        }
        // ⌃ combinations belong to other shortcuts.
        guard !modifiers.contains(.control) else {
            self = .passThrough
            return
        }
        let plain = Self.plain(keyCode: keyCode, characters: characters, shift: modifiers.contains(.shift))
        guard modifiers.contains(.option) else {
            self = plain
            return
        }
        // With ⌥ only what types is ours: ⌥Tab, ⌥← and the like go on.
        switch plain {
        case .key(.text), .textInput: self = .textInput
        default: self = .passThrough
        }
    }

    /// Goes to the text input rather than straight to the panel: a key that may type,
    /// except Space, which presses the row Tab chose. Delete too: Korean takes back the
    /// last letter of a syllable (한 to 하) by rewriting it. What the text input leaves
    /// alone comes back to the panel.
    public var mayType: Bool {
        switch self {
        case .textInput, .key(.deleteBackward): true
        case .key(.text(let text)): text != " "
        default: false
        }
    }

    /// What a key means with no ⌘, ⌥ or ⌃ held.
    private static func plain(keyCode: UInt16, characters: String, shift: Bool) -> PanelKeyRoute {
        typealias Code = KeyCombo.KeyCode
        switch keyCode {
        case Code.upArrow: return .key(.up)
        case Code.downArrow: return .key(.down)
        case Code.leftArrow: return .key(.left)
        case Code.rightArrow: return .key(.right)
        case Code.returnKey, Code.keypadEnter: return .key(.returnKey)
        case Code.escape: return .key(.escape)
        case Code.delete: return .key(.deleteBackward)
        case Code.tab: return .key(shift ? .backTab : .tab)
        // Forward delete, Home/End, Page Up/Down, Help, F-keys: nothing here.
        case Code.forwardDelete, 115, 119, 116, 121, 114: return .passThrough
        case _ where KeyCombo.functionKeys.contains(keyCode): return .passThrough
        default:
            // No characters: a dead key, waiting for the letter it goes on.
            guard !characters.isEmpty else { return .textInput }
            // Function-key characters (arrows on other keyboards and the like) are in
            // Unicode's private-use area: not text.
            let isFunction = characters.unicodeScalars.contains { (0xF700...0xF8FF).contains($0.value) }
            return isFunction ? .passThrough : .key(.text(characters))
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
