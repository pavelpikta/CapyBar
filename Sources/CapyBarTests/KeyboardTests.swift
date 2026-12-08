import CapyBarCore
import Foundation

// The panel driven only from the keyboard: arrows, typing, Return, Escape, Delete.

extension PanelNavigator {
    /// One row of tiles.
    mutating func setZones(_ newZones: [Zone], rows newRows: [String], tiles newTiles: Range<Int>) {
        setZones(newZones, rows: newRows, tiles: [newTiles])
    }
}

@MainActor
func keyboardTests() {
    let titles = [
        "Raycast", "Dropbox", "iStat Menus", "1Password", "Slack", "Stats", "Shottr", "LuLu", "Codex",
    ]
    func navigator(columns: Int = 4) -> PanelNavigator { PanelNavigator(titles: titles, columns: columns) }
    func type(_ text: String, into nav: inout PanelNavigator) {
        for character in text { _ = nav.handle(.text(String(character))) }
    }
    func title(_ nav: PanelNavigator) -> String? { nav.selectedIndex.map { titles[$0] } }
    /// Tab from wherever the focus is until it reaches the settings rows.
    func tabIntoSettings(_ nav: inout PanelNavigator) {
        for _ in 0..<nav.zones.count where nav.focus != .settingsRows { _ = nav.handle(.tab) }
    }

    section("Keyboard: opening the panel")
    do {
        var nav = navigator()
        check(nav.selection == nil, "opened by a click: nothing is selected")
        nav.beginKeyboardUse()
        check(title(nav) == "Raycast", "opened by the shortcut: the first icon is selected")
        check(nav.handle(.returnKey) == .open(0), "Return right away opens the first icon")
        var empty = PanelNavigator(titles: [], columns: 4)
        empty.beginKeyboardUse()
        check(empty.selection == nil, "an empty panel selects nothing")
        check(
            empty.handle(.returnKey) == .handled && empty.handle(.down) == .handled,
            "keys on an empty panel do nothing"
        )
    }

    section("Keyboard: arrows move through the grid (4 columns, 9 icons)")
    do {
        var nav = navigator()
        check(nav.handle(.right) == .handled && title(nav) == "Raycast", "first arrow selects the first icon")
        _ = nav.handle(.right)
        check(title(nav) == "Dropbox", "→ next icon")
        _ = nav.handle(.left)
        _ = nav.handle(.left)
        check(title(nav) == "Codex", "← from the first wraps to the last")
        _ = nav.handle(.right)
        check(title(nav) == "Raycast", "→ from the last wraps to the first")
        _ = nav.handle(.down)
        check(title(nav) == "Slack", "↓ one row down")
        _ = nav.handle(.down)
        check(title(nav) == "Codex", "↓ again into the last row")
        _ = nav.handle(.down)
        check(title(nav) == "Codex", "↓ in the last row stays")
        _ = nav.handle(.up)
        _ = nav.handle(.up)
        _ = nav.handle(.up)
        check(title(nav) == "Raycast", "↑ stops at the top row")

        var short = navigator()
        for _ in 0..<7 { _ = short.handle(.right) }  // index 6, Shottr, middle row
        check(title(short) == "Shottr", "set up: third icon of the second row")
        _ = short.handle(.down)
        check(title(short) == "Codex", "↓ above the short last row lands on its last icon")
        var fresh = navigator()
        _ = fresh.handle(.left)
        check(title(fresh) == "Codex", "a first ← selects the last icon")
        var up = navigator()
        _ = up.handle(.up)
        check(title(up) == "Codex", "a first ↑ selects the last icon too")
    }

    section("Keyboard: typing filters")
    do {
        var nav = navigator()
        type("st", into: &nav)
        check(nav.query == "st" && nav.isSearching, "typed text becomes the query")
        // "Stats" starts with it; the two that only contain it keep their panel order.
        check(
            nav.results.map { titles[$0] } == ["Stats", "Raycast", "iStat Menus"], "only matches, best first")
        check(title(nav) == "Stats", "the best match is selected")
        check(nav.handle(.returnKey) == .open(5), "Return opens it by its index in the full list")
        _ = nav.handle(.right)
        check(title(nav) == "Raycast", "arrows move among the matches")
        check(nav.handle(.returnKey) == .open(0), "Return opens the selected match")

        type("x", into: &nav)
        check(nav.results.isEmpty && nav.selection == nil, "no match: nothing selected")
        check(nav.handle(.returnKey) == .handled, "Return with no match does nothing")
        check(nav.handle(.deleteBackward) == .handled && nav.query == "st", "Delete removes the last letter")
        check(title(nav) == "Stats", "matches are back, best one selected")
        _ = nav.handle(.deleteBackward)
        _ = nav.handle(.deleteBackward)
        check(
            nav.query.isEmpty && nav.results.count == titles.count, "deleting everything shows every icon again"
        )
        check(nav.handle(.deleteBackward) == .handled, "Delete in the emptied field is swallowed, no beep")
        var closed = navigator()
        check(closed.handle(.deleteBackward) == .ignored, "Delete with no search at all is not ours")
    }

    section("Keyboard: text that is not a search")
    do {
        var nav = navigator()
        check(nav.handle(.text(" ")) == .handled && nav.query.isEmpty, "a leading space is ignored")
        check(nav.handle(.text("\u{7F}")) == .ignored, "control characters are not typed")
        check(nav.handle(.text("\r")) == .ignored, "a newline is not typed")
        type("ray cast", into: &nav)
        check(nav.query == "ray cast", "spaces inside the query are kept")
        var long = navigator()
        type(String(repeating: "a", count: 100), into: &long)
        check(long.query.count == PanelNavigator.maxQueryLength, "the query has a length limit")
    }

    section("Keyboard: editing the search field directly")
    do {
        var nav = navigator()
        nav.setQuery("drop")
        check(
            nav.query == "drop" && title(nav) == "Dropbox", "a pasted query filters and selects the best match")
        nav.setQuery("dr\nop")
        check(nav.query == "drop", "line breaks in pasted text are dropped")
        nav.setQuery("   ")
        check(nav.query.isEmpty && nav.results.count == titles.count, "a blank field is no search")
        nav.setQuery(String(repeating: "b", count: 200))
        check(nav.query.count == PanelNavigator.maxQueryLength, "a long paste is cut to the limit")
        nav.setQuery("👩‍💻")
        check(nav.query == "👩‍💻", "a joined emoji keeps its joiner")
        nav.setQuery("می‌خواهم")
        check(nav.query == "می‌خواهم", "a Persian word keeps its zero-width non-joiner")
        nav.setQuery("a\u{200E}b\u{202E}c")
        check(nav.query == "abc", "direction marks on their own are dropped")
        _ = nav.handle(.text("\u{200F}"))
        check(nav.query == "abc", "a typed direction mark adds nothing")
    }

    section("Keyboard: what an input method composes")
    do {
        var nav = navigator()
        nav.setMarkedText("か")
        check(nav.isSearchFieldOpen && nav.markedText == "か", "composing opens the field and shows the text")
        check(nav.query.isEmpty && nav.results.count == titles.count, "composed text is not searched for yet")
        type("d", into: &nav)
        nav.setMarkedText("r")
        check(nav.completion == nil, "no grey rest while composing: it would not line up")
        nav.setMarkedText("")
        check(nav.markedText.isEmpty && nav.completion != nil, "done composing: the grey rest is back")
        nav.setMarkedText("\nx")
        check(nav.markedText == " x", "a line break in composed text shows as a space")
        nav.clearSearch()
        check(nav.markedText.isEmpty && nav.query.isEmpty, "clearing drops what was composed")
        nav.setMarkedText("é")
        nav.reset()
        check(nav.markedText.isEmpty, "closing the panel drops it too")

        var onRow = navigator()
        onRow.setZones([.icons, .settings, .vpn])
        _ = onRow.handle(.tab)
        _ = onRow.handle(.tab)
        onRow.setMarkedText("ㅎ")
        check(onRow.focus == .icons, "composing on a row moves the keys to the icons, like typing")
        var rewritten = navigator()
        rewritten.setZones([.icons, .settings])
        _ = rewritten.handle(.tab)
        _ = rewritten.handle(.tab)
        rewritten.setQuery("é")
        check(rewritten.focus == .icons && rewritten.isSearchFieldOpen, "a rewritten query is a search too")
    }

    section("Keyboard: Escape")
    do {
        var nav = navigator()
        type("drop", into: &nav)
        check(nav.handle(.escape) == .handled, "Escape while searching is handled")
        check(nav.query.isEmpty && nav.results.count == titles.count, "it clears the search")
        check(nav.isSearchFieldOpen, "and the field stays, so the panel doesn't jump")
        check(title(nav) == "Dropbox", "and keeps the icon that was selected")
        check(nav.handle(.escape) == .close, "Escape again closes the panel")
        nav.reset()
        check(nav.query.isEmpty && nav.selection == nil, "closing resets query and selection")
    }

    section("Keyboard: the icons change while the panel is open")
    do {
        var nav = navigator()
        _ = nav.handle(.right)
        _ = nav.handle(.right)  // Dropbox
        nav.update(titles: ["Raycast", "Slack", "Dropbox"])
        check(nav.selectedIndex == 2, "the selected icon stays selected at its new place")
        nav.update(titles: ["Raycast"])
        check(nav.selectedIndex == 0, "its icon gone: the selection moves to an icon that is left")
        nav.update(titles: [])
        check(nav.selection == nil, "no icons: no selection")

        var searching = navigator()
        type("s", into: &searching)
        searching.update(titles: ["Slack", "Raycast"])
        check(
            searching.query == "s"
                && searching.results.map { ["Slack", "Raycast"][$0] } == ["Slack", "Raycast"],
            "the query survives a rescan")
    }

    section("Keyboard: the search field")
    do {
        var nav = navigator()
        check(!nav.isSearchFieldOpen, "the field is hidden when the panel opens")
        nav.openSearch()
        check(nav.isSearchFieldOpen && nav.query.isEmpty, "⌘F shows an empty field")
        check(title(nav) == "Raycast", "and selects the first icon, so Return works")
        check(nav.handle(.deleteBackward) == .handled, "Delete in the empty field is swallowed, no beep")
        check(nav.handle(.escape) == .close, "Escape in the empty field closes the panel, as in Spotlight")

        var typed = navigator()
        _ = typed.handle(.text("d"))
        check(typed.isSearchFieldOpen, "typing on the icons opens the field")
        typed.paste("rop\n")
        check(typed.query == "drop" && title(typed) == "Dropbox", "⌘V adds the pasted text")
        typed.clearSearch()
        check(typed.isSearchFieldOpen && typed.query.isEmpty, "the clear button empties the field and keeps it")
        check(title(typed) == "Dropbox", "the icon found stays selected")
        var pasted = navigator()
        pasted.paste("sla")
        check(pasted.isSearchFieldOpen && title(pasted) == "Slack", "pasting with the field hidden opens it")
        pasted.reset()
        check(!pasted.isSearchFieldOpen, "closing the panel hides the field")
    }

    section("Keyboard: what each key-down means (PanelKeyRoute)")
    do {
        func route(_ code: UInt16, _ chars: String = "", _ mods: KeyCombo.Modifiers = []) -> PanelKeyRoute {
            PanelKeyRoute(keyCode: code, characters: chars, modifiers: mods)
        }
        check(route(3, "f", [.command]) == .openSearch, "⌘F opens search")
        check(
            route(3, "а", [.command]) == .openSearch, "⌘F also with a Russian layout (same key, other letter)")
        check(route(3, "F", [.command, .shift]) == .passThrough, "⇧⌘F is not ours")
        check(route(9, "v", [.command]) == .paste, "⌘V pastes into the search")
        check(route(12, "q", [.command]) == .passThrough, "⌘Q and other menu shortcuts go on")
        check(route(43, ",", [.command]) == .passThrough, "⌘, goes on")
        check(route(123) == .key(.left) && route(124) == .key(.right), "← and → move through the icons")
        check(route(126) == .key(.up) && route(125) == .key(.down), "↑ and ↓ move a row")
        check(route(123, "", [.shift]) == .key(.left), "Shift does not stop the arrows")
        check(route(36) == .key(.returnKey) && route(76) == .key(.returnKey), "Return and keypad Enter open")
        check(route(53) == .key(.escape), "Escape")
        check(route(51) == .key(.deleteBackward), "Delete")
        check(route(0, "a") == .key(.text("a")), "a letter types")
        check(route(0, "A", [.shift]) == .key(.text("A")), "Shift+letter types")
        check(route(0, "ф") == .key(.text("ф")), "letters of any layout type")
        check(route(0, "ą", [.option]) == .textInput, "⌥ letters type through the text input (Polish ą)")
        check(route(0, "Ą", [.option, .shift]) == .textInput, "so do ⇧⌥ letters")
        check(route(0, "a").mayType && route(0, "ą", [.option]).mayType, "letters go to the text input")
        check(!route(49, " ").mayType, "Space does not: it presses the row Tab chose")
        check(!route(36).mayType && !route(123).mayType, "nor Return and the arrows")
        check(route(51).mayType, "Delete goes to the text input: Korean takes a letter off a syllable")
        check(route(0, "a", [.control]) == .passThrough, "⌃ combinations are left alone")
        check(route(48, "\t") == .key(.tab), "Tab moves to the next zone, never types")
        check(route(48, "\u{19}", [.shift]) == .key(.backTab), "⇧Tab moves back")
        check(route(48, "\t", [.option]) == .passThrough, "⌥Tab is left alone")
        check(route(126, "", [.option]) == .key(.moveItemUp), "⌥↑ moves a settings row up")
        check(route(125, "", [.option]) == .key(.moveItemDown), "⌥↓ moves it down")
        check(route(123, "", [.option]) == .passThrough, "⌥← is left alone")
        check(route(117) == .passThrough, "forward delete is not ours")
        check(route(96, "\u{F708}") == .passThrough, "F5 is not text")
        check(route(200, "\u{F700}") == .passThrough, "function-key characters are never typed")
        check(route(0, "") == .textInput, "a dead key goes to the text input, which puts the accent on")
        check(route(0, "", [.option]) == .textInput, "so does a ⌥ dead key (⌥E on a US keyboard)")
        check(route(36, "\r", [.option]) == .passThrough, "⌥Return is left alone")
        check(route(96, "\u{F708}", [.option]) == .passThrough, "⌥F5 is left alone")
    }

    section("Keyboard: Tab moves between zones")
    do {
        var nav = navigator()
        nav.setZones([.icons, .settings, .vpn, .update])
        check(nav.focus == nil && nav.isOnIcons, "nothing chosen yet: the keys go to the icons")
        check(nav.handle(.tab) == .handled && nav.focus == .icons, "Tab from nothing: the icons")
        check(title(nav) == "Raycast", "arriving at the icons selects the first")
        _ = nav.handle(.right)
        _ = nav.handle(.tab)
        check(nav.focus == .settings && nav.handle(.returnKey) == .activate(.settings), "Tab: the gear")
        _ = nav.handle(.tab)
        check(nav.focus == .vpn && !nav.isOnIcons, "Tab: the VPN row")
        check(nav.handle(.returnKey) == .activate(.vpn), "Return presses the VPN row")
        check(nav.handle(.text(" ")) == .activate(.vpn), "so does Space")
        check(nav.handle(.down) == .handled && nav.focus == .update, "↓ from the VPN row: the update row")
        check(nav.handle(.up) == .handled && nav.focus == .vpn, "↑ back")
        _ = nav.handle(.tab)
        check(nav.focus == .update, "Tab: the update row")
        _ = nav.handle(.tab)
        check(nav.focus == .icons && title(nav) == "Dropbox", "Tab wraps to the icons, keeping the selection")
        _ = nav.handle(.backTab)
        check(nav.focus == .update, "⇧Tab wraps back to the last row")
        check(nav.handle(.escape) == .close, "Escape still closes")

        var fresh = navigator()
        fresh.setZones([.icons, .settings, .vpn])
        _ = fresh.handle(.backTab)
        check(fresh.focus == .vpn, "⇧Tab from nothing: the last zone")

        var fromShortcut = navigator()
        fromShortcut.setZones([.icons, .settings, .vpn])
        fromShortcut.openSearch()
        check(title(fromShortcut) == "Raycast", "set up: the shortcut selected the first icon")
        _ = fromShortcut.handle(.tab)
        check(fromShortcut.focus == .settings, "an icon already selected: the first Tab goes on to the gear")
        var arrowed = navigator()
        arrowed.setZones([.icons, .settings, .vpn])
        _ = arrowed.handle(.right)
        _ = arrowed.handle(.backTab)
        check(arrowed.focus == .vpn, "⇧Tab from a selected icon: the last zone")
    }

    section("Keyboard: typing from a row goes back to the icons")
    do {
        var nav = navigator()
        nav.setZones([.icons, .settings, .vpn])
        _ = nav.handle(.tab)
        _ = nav.handle(.tab)
        type("sl", into: &nav)
        check(nav.focus == .icons && nav.query == "sl" && title(nav) == "Slack", "typing searches the icons")
        check(nav.handle(.returnKey) == .open(4), "and Return opens the match")
        _ = nav.handle(.tab)
        nav.openSearch()
        check(nav.focus == .icons, "⌘F goes back to the icons too")
        _ = nav.handle(.tab)
        nav.reset()
        check(nav.focus == nil, "a closed panel forgets the focus")
    }

    section("Keyboard: zones come and go")
    do {
        var nav = navigator()
        nav.setZones([.icons, .settings, .vpn, .update])
        _ = nav.handle(.backTab)
        check(nav.focus == .update, "set up: the update row")
        nav.setZones([.icons, .settings, .vpn])
        check(nav.focus == nil && nav.isOnIcons, "the row left: the focus goes back to the icons")

        var bare = PanelNavigator(titles: [], columns: 4)
        bare.setZones([.settings, .vpn])
        _ = bare.handle(.tab)
        _ = bare.handle(.tab)
        check(bare.focus == .vpn && bare.handle(.returnKey) == .activate(.vpn), "no icons: Tab still reaches the rows")
        var empty = PanelNavigator(titles: [], columns: 4)
        empty.setZones([])
        check(empty.handle(.tab) == .handled && empty.focus == nil, "no zones: Tab does nothing")
    }

    section("Keyboard: Tab goes on into open settings")
    do {
        var nav = navigator()
        nav.setZones([.icons, .settings, .settingsRows], rows: ["a", "b", "c"])
        _ = nav.handle(.backTab)
        check(nav.focus == .settingsRows && nav.row == 0, "arriving at the rows chooses the first")
        check(nav.handle(.up) == .handled && nav.row == 0, "↑ stops at the first row")
        _ = nav.handle(.down)
        _ = nav.handle(.down)
        _ = nav.handle(.down)
        check(nav.row == 2 && nav.rowID == "c", "↓ stops at the last row")
        check(nav.handle(.left) == .handled && nav.row == 2, "← in a list does nothing")
        check(nav.handle(.text(" ")) == .activate(.settingsRows), "Space presses the row")
        check(nav.handle(.moveItemUp) == .moveRow(2, by: -1), "⌥↑ asks to move the row up")
        check(nav.handle(.moveItemDown) == .moveRow(2, by: 1), "⌥↓ asks to move it down")
        _ = nav.handle(.backTab)
        check(nav.focus == .settings, "⇧Tab: the gear")
        check(nav.handle(.moveItemUp) == .handled, "⌥↑ outside the rows does nothing")
        _ = nav.handle(.tab)
        check(nav.row == 0, "Tab back into settings: their first row, as in a form")

        nav.setZones([.icons, .settings])
        check(nav.focus == nil, "settings closed: the focus goes back to the icons")
        nav.reset()
        check(nav.row == nil, "a closed panel forgets the row")
        var icons = navigator()
        check(icons.handle(.moveItemUp) == .ignored, "⌥↑ on the icons is not ours")
    }

    section("Keyboard: arrows go on past the icons")
    do {
        // Rows of four: Raycast…1Password, Slack…LuLu, Codex.
        var nav = navigator()
        nav.setZones([.icons, .settings, .vpn, .update, .settingsRows], rows: ["a1", "t1", "t2", "r1"], tiles: 1..<3)
        nav.beginKeyboardUse()
        _ = nav.handle(.right)
        _ = nav.handle(.right)
        _ = nav.handle(.right)
        check(title(nav) == "1Password", "set up: the end of the first row")
        check(nav.handle(.right) == .handled && nav.focus == .settings, "→ from the end of the first row: the gear")
        _ = nav.handle(.right)
        check(nav.focus == .icons && title(nav) == "Slack", "→ from the gear: the next row")
        _ = nav.handle(.left)
        check(nav.focus == .settings, "← from the start of the second row: the gear")
        _ = nav.handle(.left)
        check(nav.isOnIcons && title(nav) == "1Password", "← from the gear: the end of the first row")
        _ = nav.handle(.down)
        _ = nav.handle(.down)
        check(title(nav) == "Codex", "↓ into a short last row lands on its last icon")
        check(nav.handle(.down) == .handled && nav.focus == .vpn, "↓ from the last row: the row under the icons")
        _ = nav.handle(.down)
        check(nav.focus == .update, "↓ the next row")
        _ = nav.handle(.down)
        check(nav.focus == .settingsRows && nav.rowID == "a1", "↓ into settings: their first row")
        _ = nav.handle(.down)
        check(nav.rowID == "t1", "↓ on through settings")
        _ = nav.handle(.up)
        _ = nav.handle(.up)
        check(nav.focus == .update, "↑ from the first settings row: the row above")
        _ = nav.handle(.up)
        _ = nav.handle(.up)
        check(nav.isOnIcons && title(nav) == "Codex", "↑ from the first row under the icons: the icon left")
        _ = nav.handle(.tab)
        check(nav.focus == .settings, "Tab still works")
        check(nav.handle(.down) == .handled && nav.focus == .vpn, "↓ from the gear: the row under the icons")
        check(nav.handle(.up) == .handled && nav.isOnIcons, "and ↑ goes to the icons")

        var oneRow = PanelNavigator(titles: ["A", "B"], columns: 4)
        oneRow.setZones([.icons, .settings])
        oneRow.beginKeyboardUse()
        _ = oneRow.handle(.right)
        check(oneRow.handle(.right) == .handled && oneRow.focus == .settings, "one row: → from the end, the gear")
        _ = oneRow.handle(.right)
        check(oneRow.selection == 0 && oneRow.isOnIcons, "→ from the gear wraps to the first icon")
        _ = oneRow.handle(.left)
        check(oneRow.focus == .settings, "← from the first icon wraps to the gear")
        check(oneRow.handle(.down) == .handled && oneRow.focus == .settings, "nothing under the icons: ↓ stays")
        var manyRows = navigator()
        manyRows.setZones([.icons, .settings])
        manyRows.beginKeyboardUse()
        _ = manyRows.handle(.left)
        check(title(manyRows) == "Codex", "several rows: ← from the first icon wraps to the last, past the gear")

        var paused = PanelNavigator(titles: [], columns: 4)
        paused.setZones([.resume, .settings, .vpn])
        check(paused.handle(.down) == .handled && paused.focus == .resume, "no icons: an arrow starts at the top")
        _ = paused.handle(.right)
        check(paused.focus == .settings, "→ from Hide Again: the gear")
        _ = paused.handle(.left)
        check(paused.focus == .resume, "← back")
        _ = paused.handle(.down)
        check(paused.focus == .vpn, "↓ the row under it")
        _ = paused.handle(.up)
        check(paused.focus == .resume, "↑ back to Hide Again")

        var search = navigator()
        search.setZones([.icons, .settings, .vpn])
        type("zzz", into: &search)
        check(search.results.isEmpty && search.handle(.down) == .handled, "set up: nothing matches")
        check(search.focus == .vpn, "nothing matches: ↓ still goes on")
        check(search.handle(.up) == .handled && search.focus == .settings, "↑ back: the gear, not empty icons")
        var searchNoRows = navigator()
        searchNoRows.setZones([.icons, .settings])
        type("zzz", into: &searchNoRows)
        check(searchNoRows.handle(.right) == .handled && searchNoRows.focus == .settings, "nothing matches: → the gear")
        _ = searchNoRows.handle(.left)
        check(searchNoRows.focus == .settings, "← on the gear with nothing to go to stays")
        type("a", into: &searchNoRows)
        check(searchNoRows.query == "zzza" && searchNoRows.isOnIcons, "typing on the gear still searches")
    }

    section("Keyboard: tiles side by side above the rows")
    do {
        var nav = navigator()
        // Three tiles in a row, then rows under them, like settings.
        nav.setZones([.icons, .settings, .settingsRows], rows: ["t1", "t2", "t3", "r1", "r2"], tiles: 0..<3)
        tabIntoSettings(&nav)
        check(nav.rowID == "t1", "arriving at the rows chooses the first tile")
        check(nav.handle(.left) == .handled && nav.rowID == "t1", "← stops at the first tile")
        check(nav.handle(.up) == .handled && nav.focus == .icons, "↑ from a tile with nothing above: out of settings")
        tabIntoSettings(&nav)
        check(nav.focus == .settingsRows && nav.rowID == "t1", "Tab back: the tiles, at the tile left")
        _ = nav.handle(.right)
        check(nav.rowID == "t2", "→ the next tile")
        _ = nav.handle(.right)
        check(nav.handle(.right) == .handled && nav.rowID == "t3", "→ stops at the last tile, not on the row under it")
        _ = nav.handle(.left)
        check(nav.handle(.down) == .handled && nav.rowID == "r1", "↓ from a tile: the first row under the tiles")
        check(nav.handle(.right) == .handled && nav.rowID == "r1", "→ on a row does nothing")
        _ = nav.handle(.down)
        check(nav.rowID == "r2", "↓ under the tiles steps a row")
        _ = nav.handle(.up)
        check(nav.handle(.up) == .handled && nav.rowID == "t2", "↑ from the first row: back to the tile ↓ left")
        nav.reset()
        tabIntoSettings(&nav)
        _ = nav.handle(.down)
        _ = nav.handle(.up)
        check(nav.rowID == "t1", "after the panel closed, ↑ goes back to the first tile")

        var onlyTiles = navigator()
        onlyTiles.setZones([.settingsRows], rows: ["t1", "t2"], tiles: 0..<2)
        _ = onlyTiles.handle(.tab)
        check(onlyTiles.handle(.down) == .handled && onlyTiles.rowID == "t1", "nothing under the tiles: ↓ stays")

        // No apps: the tiles come first, right under the rows above settings.
        var noApps = navigator()
        noApps.setZones([.icons, .settings, .vpn, .settingsRows], rows: ["t1", "t2", "t3", "r1"], tiles: 0..<3)
        tabIntoSettings(&noApps)
        _ = noApps.handle(.right)
        check(noApps.rowID == "t2", "set up: the second tile")
        check(noApps.handle(.up) == .handled && noApps.focus == .vpn, "↑ from a tile: the row above settings")
        _ = noApps.handle(.down)
        check(noApps.focus == .settingsRows && noApps.rowID == "t2", "↓ back: the tile ↑ left, not the first")
        var tooMany = navigator()
        tooMany.setZones([.settingsRows], rows: ["a"], tiles: 0..<5)
        check(tooMany.tileRows == [0..<1], "never more tiles than rows")
    }

    section("Keyboard: tiles between the apps and the card")
    do {
        var nav = navigator()
        // Like settings: two apps, three tiles, then a card of two rows.
        let rows = ["a1", "a2", "t1", "t2", "t3", "r1", "r2"]
        nav.setZones([.icons, .settings, .settingsRows], rows: rows, tiles: 2..<5)
        tabIntoSettings(&nav)
        check(nav.rowID == "a1", "arriving at the rows chooses the first app")
        check(nav.handle(.right) == .handled && nav.rowID == "a1", "→ on an app does nothing")
        _ = nav.handle(.down)
        _ = nav.handle(.down)
        check(nav.rowID == "t1", "↓ from the last app: the first tile")
        _ = nav.handle(.right)
        check(nav.handle(.right) == .handled && nav.rowID == "t3", "→ steps the tiles")
        check(nav.handle(.right) == .handled && nav.rowID == "t3", "→ stops at the last tile, not on the row after it")
        _ = nav.handle(.left)
        check(nav.handle(.up) == .handled && nav.rowID == "a2", "↑ from a tile: the last app")
        _ = nav.handle(.down)
        check(nav.rowID == "t2", "↓ back: the tile ↑ left")
        _ = nav.handle(.down)
        check(nav.rowID == "r1", "↓ from a tile: the first row of the card")
        _ = nav.handle(.up)
        check(nav.rowID == "t2", "↑ from the card: the tile ↓ left")
        check(nav.handle(.moveItemUp) == .moveRow(3, by: -1), "⌥↑ on a tile: the controller decides")
        nav.setZones([.icons, .settings, .settingsRows], rows: ["a0"] + rows, tiles: 3..<6)
        check(nav.rowID == "t2" && nav.row == 4, "an app added above: still the same tile")
        _ = nav.handle(.down)
        _ = nav.handle(.up)
        check(nav.rowID == "t2", "and the arrows still come back to it")
    }

    section("Keyboard: a second row of tiles under the card")
    do {
        var nav = navigator()
        // Like settings: an app, three tiles, a card of two rows, then two buttons side by side.
        let rows = ["a1", "t1", "t2", "t3", "r1", "r2", "s1", "s2"]
        nav.setZones([.icons, .settings, .settingsRows], rows: rows, tiles: [1..<4, 6..<8])
        tabIntoSettings(&nav)
        for _ in 0..<4 { _ = nav.handle(.down) }
        check(nav.rowID == "s1", "↓ from the card's last row: the first button")
        check(nav.handle(.down) == .handled && nav.rowID == "s1", "nothing under the buttons: ↓ stays")
        check(nav.handle(.left) == .handled && nav.rowID == "s1", "← stops at the first button")
        _ = nav.handle(.right)
        check(nav.rowID == "s2", "→ the next button")
        check(nav.handle(.right) == .handled && nav.rowID == "s2", "→ stops at the last button")
        _ = nav.handle(.up)
        check(nav.rowID == "r2", "↑ from a button: the card's last row")
        _ = nav.handle(.down)
        check(nav.rowID == "s2", "↓ back: the button ↑ left")
        _ = nav.handle(.up)
        _ = nav.handle(.up)
        _ = nav.handle(.up)
        check(nav.rowID == "t1", "the tiles above keep their own place")
        _ = nav.handle(.right)
        _ = nav.handle(.tab)
        _ = nav.handle(.tab)
        check(nav.rowID == "s2", "Tab from the card: the buttons, at the one left")
        _ = nav.handle(.backTab)
        _ = nav.handle(.backTab)
        check(nav.rowID == "t2", "⇧Tab twice: the tiles, at the one left")
        _ = nav.handle(.backTab)
        check(nav.rowID == "a1", "⇧Tab again: the apps")
        nav.setZones([.icons, .settings, .settingsRows], rows: ["a0"] + rows, tiles: [2..<5, 7..<9])
        check(nav.rowID == "a1", "an app added above: still the same row")
        for _ in 0..<5 { _ = nav.handle(.down) }
        check(nav.rowID == "s2", "and the buttons still remember the one left")
        nav.reset()
        tabIntoSettings(&nav)
        for _ in 0..<5 { _ = nav.handle(.down) }
        check(nav.rowID == "s1", "after the panel closed, the first button again")

        // Two rows of tiles one right under the other.
        var stacked = navigator()
        stacked.setZones([.settingsRows], rows: ["t1", "t2", "u1", "u2"], tiles: [0..<2, 2..<4])
        _ = stacked.handle(.tab)
        _ = stacked.handle(.right)
        _ = stacked.handle(.down)
        check(stacked.rowID == "u1", "↓ from a row of tiles onto another: its first tile")
        _ = stacked.handle(.right)
        _ = stacked.handle(.up)
        check(stacked.rowID == "t2", "↑ back: the tile ↓ left")
        _ = stacked.handle(.down)
        check(stacked.rowID == "u2", "↓ again: the tile ↑ left")
    }

    section("Keyboard: Tab stops at each part of settings")
    do {
        var nav = navigator()
        // Two apps, three tiles, a card of two rows.
        let rows = ["a1", "a2", "t1", "t2", "t3", "r1", "r2"]
        nav.setZones([.icons, .settings, .vpn, .settingsRows], rows: rows, tiles: 2..<5)
        tabIntoSettings(&nav)
        check(nav.rowID == "a1", "Tab into settings: the first app")
        _ = nav.handle(.down)
        _ = nav.handle(.tab)
        check(nav.focus == .settingsRows && nav.rowID == "t1", "Tab from an app: the tiles, not out of settings")
        _ = nav.handle(.right)
        _ = nav.handle(.tab)
        check(nav.rowID == "r1", "Tab from a tile: the card")
        _ = nav.handle(.backTab)
        check(nav.rowID == "t2", "⇧Tab from the card: the tile left")
        _ = nav.handle(.backTab)
        check(nav.rowID == "a1", "⇧Tab from the tiles: the first app")
        _ = nav.handle(.backTab)
        check(nav.focus == .vpn, "⇧Tab from the first part: out to the row above")
        _ = nav.handle(.tab)
        check(nav.focus == .settingsRows && nav.rowID == "a1", "Tab back in: the first part again")
        _ = nav.handle(.tab)
        _ = nav.handle(.tab)
        _ = nav.handle(.tab)
        check(nav.focus == .icons, "Tab from the last part: round to the icons")
        _ = nav.handle(.backTab)
        check(nav.focus == .settingsRows && nav.rowID == "r1", "⇧Tab into settings: their last part")
    }

    section("Keyboard: the gear comes right after the icons")
    do {
        var shown = PanelNavigator.Shown()
        shown.icons = true
        shown.vpn = true
        shown.update = true
        shown.moveToApplications = true
        check(
            PanelNavigator.zones(for: shown) == [.icons, .settings, .vpn, .update, .moveToApplications],
            "icons, gear, then the rows under them")
        shown.settings = true
        check(PanelNavigator.zones(for: shown).last == .settingsRows, "open settings come last, as drawn")
        check(PanelNavigator.zones(for: PanelNavigator.Shown()) == [.settings], "the gear is always there")

        var paused = PanelNavigator.Shown()
        paused.resume = true
        check(PanelNavigator.zones(for: paused) == [.resume, .settings], "paused: Hide Again first, then the gear")
        var nothingHidden = PanelNavigator.Shown()
        nothingHidden.chooseApps = true
        check(
            PanelNavigator.zones(for: nothingHidden) == [.chooseApps, .settings],
            "nothing hidden: Choose Apps… first, then the gear")
    }

    section("Keyboard: buttons in place of the icons")
    do {
        var nav = PanelNavigator(titles: [], columns: 4)
        nav.setZones([.resume, .settings])
        _ = nav.handle(.tab)
        check(nav.focus == .resume && nav.handle(.returnKey) == .activate(.resume), "Tab reaches Hide Again")
        _ = nav.handle(.tab)
        _ = nav.handle(.tab)
        check(nav.focus == .resume, "and comes back to it")
        nav.setZones([.chooseApps, .settings, .moveToApplications])
        check(nav.focus == nil, "Hide Again went: the focus goes too")
        _ = nav.handle(.tab)
        check(nav.handle(.text(" ")) == .activate(.chooseApps), "Space presses Choose Apps…")
        _ = nav.handle(.backTab)
        check(
            nav.focus == .moveToApplications && nav.handle(.returnKey) == .activate(.moveToApplications),
            "⇧Tab reaches Move to Applications")
    }

    section("Keyboard: a held key presses once")
    do {
        var nav = navigator()
        nav.setZones([.icons, .settings, .settingsRows], rows: ["a", "b"])
        _ = nav.handle(.backTab)
        check(nav.handle(.text(" ")) == .activate(.settingsRows), "Space presses the row")
        check(nav.handle(.text(" "), isRepeat: true) == .handled, "held Space does not press again")
        check(nav.handle(.returnKey, isRepeat: true) == .handled, "nor held Return")
        _ = nav.handle(.down, isRepeat: true)
        check(nav.row == 1, "held arrows still move")
        check(nav.handle(.moveItemUp, isRepeat: true) == .moveRow(1, by: -1), "held ⌥↑ still moves the row")
        _ = nav.handle(.tab)
        check(nav.handle(.returnKey, isRepeat: true) == .handled, "held Return does not open an icon")
        check(nav.handle(.returnKey) == .open(0), "a fresh Return does")
        type("sl", into: &nav)
        _ = nav.handle(.text("a"), isRepeat: true)
        check(nav.query == "sla", "held letters still type")
    }

    section("Keyboard: the row stays on the same app")
    do {
        var nav = navigator()
        let zones: [PanelNavigator.Zone] = [.icons, .settings, .settingsRows]
        nav.setZones(zones, rows: ["slack", "zoom"])
        _ = nav.handle(.backTab)
        _ = nav.handle(.down)
        check(nav.rowID == "zoom", "set up: Zoom chosen")
        nav.setZones(zones, rows: ["dropbox", "slack", "zoom"])
        check(nav.rowID == "zoom" && nav.row == 2, "an app added above: still Zoom")
        check(nav.handle(.moveItemUp) == .moveRow(2, by: -1), "⌥↑ moves Zoom, from where it is now")
        nav.setZones(zones, rows: ["dropbox", "zoom", "slack"])
        check(nav.rowID == "zoom" && nav.row == 1, "after the move the choice is still Zoom")
        nav.setZones(zones, rows: ["dropbox", "slack"])
        check(nav.rowID == nil, "Zoom left: no row chosen, rather than another app")
        check(nav.handle(.text(" ")) == .activate(.settingsRows), "Space then presses nothing (no row ID)")
        _ = nav.handle(.down)
        check(nav.rowID == "slack", "the next arrow picks up where Zoom was")
    }

    section("Keyboard: Return never presses what was not chosen")
    do {
        var nav = navigator()
        nav.setZones([.icons, .settings, .vpn])
        _ = nav.handle(.backTab)
        check(nav.focus == .vpn, "set up: the VPN row")
        nav.setZones([.icons, .settings])
        check(nav.focus == nil, "the VPN row went")
        check(nav.handle(.returnKey) == .handled, "Return does not open an icon instead")
        check(nav.handle(.returnKey) == .open(0), "the next Return does")

        nav.setZones([.icons, .settings, .update])
        _ = nav.handle(.backTab)
        nav.setZones([.icons, .settings])
        check(nav.handle(.text(" ")) == .handled && nav.query.isEmpty, "Space is swallowed too, not typed")
        nav.setZones([.icons, .settings, .update])
        _ = nav.handle(.backTab)
        nav.setZones([.icons, .settings])
        type("sl", into: &nav)
        check(nav.query == "sl", "typing goes on as usual")

        var icons = navigator()
        icons.setZones([.icons, .settings])
        _ = icons.handle(.tab)
        icons.setZones([.settings])
        icons.setZones([.icons, .settings])
        check(icons.handle(.returnKey) == .open(0), "only a lost row or button swallows Return, not lost icons")
    }

    section("Keyboard: grid columns")
    check(
        PanelMetrics.gridWidth == 248 && PanelMetrics.cell == 32, "the panel's icon row: 248 pt of 32 pt cells")
    check(PanelMetrics.columns == 7, "the 300 pt panel fits 7 icons a row beside the gear")
    // 7 cells and 6 gaps take exactly 248 pt: any extra width, padding or gap means 6
    // columns, and the arrow keys follow because they read the same numbers.
    check(
        GridLayout.columns(width: Double(PanelMetrics.gridWidth) - 0.5, cell: 32, spacing: 4) == 6,
        "half a point less wraps to 6, so the grid and the arrow keys must share these sizes")
    check(GridLayout.columns(width: 31, cell: 32, spacing: 4) == 1, "narrower than one icon: still one column")
    check(GridLayout.columns(width: 100, cell: 0, spacing: 4) == 1, "a zero-size cell does not divide by zero")
    check(GridLayout.columns(width: 68, cell: 32, spacing: 4) == 2, "exactly two cells and one gap")
}
