import CapyBarCore
import Foundation

@MainActor
func panelSearchTests() {
    section("PanelSearch")
    let titles = ["iStat Menus", "Raycast", "Dropbox", "1Password", "Bartender — Clock", "Café Notes", "Stats"]
    func names(_ query: String) -> [String] { PanelSearch.matches(query, in: titles).map { titles[$0] } }

    check(names("") == titles, "an empty query keeps every icon in panel order")
    check(names("   ") == titles, "a blank query is empty")
    check(names("ray") == ["Raycast"], "prefix match")
    check(names("RAY") == ["Raycast"], "case is ignored")
    check(names("cafe") == ["Café Notes"], "accents are ignored")
    check(
        names("stat") == ["Stats", "iStat Menus"],
        "a title that starts with the query beats one that contains it")
    check(names("menus") == ["iStat Menus"], "a word inside the title")
    check(names("clock") == ["Bartender — Clock"], "the item label after the app name is searched too")
    check(names("im") == ["iStat Menus"], "initials")
    check(names("pass") == ["1Password"], "letters after a digit")
    check(names("o") == ["Dropbox", "1Password", "Bartender — Clock", "Café Notes"], "ties keep panel order")
    check(names("notes cafe") == ["Café Notes"], "several words: each must appear, in any order")
    check(names("zzz").isEmpty, "no match gives nothing")
    check(PanelSearch.matches("x", in: []).isEmpty, "nothing to search")

    section("PanelSearch: the grey rest of the name")
    func rest(_ query: String, _ title: String) -> String? { PanelSearch.completion(of: query, in: title) }
    check(rest("cl", "CleanShot X") == "eanShot X", "the rest after what was typed")
    check(rest("CLEAN", "CleanShot X") == "Shot X", "case is ignored, the rest keeps the title's spelling")
    check(rest("cafe", "Café Notes") == " Notes", "accents are ignored")
    check(rest("ｒａｙ", "Raycast") == "cast", "full-width letters match")
    check(rest("caf", "Café Notes") == "é Notes", "an accented letter right after the query keeps its accent")
    check(rest("bartender", "Bartender — Clock") == " — Clock", "the space after the query is part of the rest")
    check(rest("bartender ", "Bartender — Clock") == "— Clock", "a typed space eats the title's space")
    check(rest("cafe   n", "Café  Notes") == "otes", "runs of spaces count as one")
    check(rest("  ray", "Raycast") == "cast", "leading spaces are skipped")
    check(rest("menus", "iStat Menus") == nil, "a word inside the title: nothing to add after the caret")
    check(rest("im", "iStat Menus") == nil, "initials: nothing to add")
    check(rest("cafe n", "CaféNotes") == nil, "a typed space needs a space in the title")
    check(rest("raycast", "Raycast") == nil, "the whole name typed: nothing left")
    check(rest("raycasts", "Raycast") == nil, "typed past the end of the name")
    check(rest("", "Raycast") == nil && rest("   ", "Raycast") == nil, "nothing typed")

    section("PanelSearch: the rest follows the selection")
    do {
        let icons = ["Dropbox", "CleanShot X", "Clipy", "Cloudflare WARP", "iStat Menus"]
        var nav = PanelNavigator(titles: icons, columns: 4)
        func type(_ text: String) { for character in text { _ = nav.handle(.text(String(character))) } }
        check(nav.completion == nil, "no query: nothing in grey")
        type("cl")
        check(nav.completion == "eanShot X", "typing selects the best match and shows the rest of its name")
        _ = nav.handle(.right)
        check(nav.completion == "ipy", "→ moves the selection, and the rest follows it")
        _ = nav.handle(.right)
        check(nav.completion == "oudflare WARP", "→ again")
        type("o")
        check(nav.completion == "udflare WARP", "one more letter shortens the rest")
        _ = nav.handle(.deleteBackward)
        check(nav.completion == "eanShot X", "Delete goes back to the best match")
        _ = nav.handle(.escape)
        check(nav.completion == nil, "Escape clears the query and the grey rest with it")

        type("flare")
        check(
            nav.completion == nil && nav.selectedIndex.map { icons[$0] } == "Cloudflare WARP",
            "a match inside the name: selected, but nothing to add after the caret")
        _ = nav.handle(.deleteBackward)
        _ = nav.handle(.deleteBackward)
        _ = nav.handle(.deleteBackward)
        _ = nav.handle(.deleteBackward)
        _ = nav.handle(.deleteBackward)
        type("zzz")
        check(nav.completion == nil, "no match: nothing in grey")

        var tabbed = PanelNavigator(titles: icons, columns: 4)
        tabbed.setZones([.icons, .settings], rows: [], tiles: 0..<0)
        _ = tabbed.handle(.text("d"))
        check(tabbed.completion == "ropbox", "on the icons")
        _ = tabbed.handle(.backTab)
        check(
            tabbed.focus == .settings && tabbed.completion == nil,
            "⇧Tab to the gear: Return no longer opens the icon, so no grey rest")
        _ = tabbed.handle(.tab)
        check(tabbed.isOnIcons && tabbed.completion == "ropbox", "Tab back to the icons shows it again")

        section("PanelSearch: Tab finishes the name first")
        var tab = PanelNavigator(titles: icons, columns: 4)
        tab.setZones([.icons, .settings], rows: [], tiles: 0..<0)
        _ = tab.handle(.text("c"))
        _ = tab.handle(.text("l"))
        _ = tab.handle(.right)
        check(tab.completion == "ipy", "Clipy chosen with →")
        check(tab.handle(.tab) == .handled, "Tab is ours")
        check(
            tab.query == "Clipy" && tab.isOnIcons && tab.completion == nil,
            "the first Tab writes the name as the icon spells it and stays on the icons")
        check(tab.selectedIndex.map { icons[$0] } == "Clipy", "the chosen icon stays chosen")
        check(tab.handle(.returnKey) == .open(2), "Return opens it")
        _ = tab.handle(.tab)
        check(tab.focus == .settings, "with nothing left to add, Tab moves on to the gear")

        var mid = PanelNavigator(titles: icons, columns: 4)
        mid.setZones([.icons, .settings], rows: [], tiles: 0..<0)
        for character in "warp" { _ = mid.handle(.text(String(character))) }
        _ = mid.handle(.tab)
        check(
            mid.query == "warp" && mid.focus == .settings,
            "a match inside the name has no grey rest: Tab moves on at once")

        var sameStart = PanelNavigator(titles: ["Stats", "Stats Pro"], columns: 4)
        sameStart.setZones([.icons, .settings], rows: [], tiles: 0..<0)
        _ = sameStart.handle(.text("s"))
        _ = sameStart.handle(.tab)
        check(
            sameStart.query == "Stats" && sameStart.results.count == 2 && sameStart.selectedIndex == 0,
            "finishing a name that another one starts with too keeps both, and the chosen one chosen")
        _ = sameStart.handle(.right)
        _ = sameStart.handle(.tab)
        check(sameStart.query == "Stats Pro" && sameStart.selectedIndex == 1, "then Tab on the other one finishes it")

        let long = "Microsoft Teams — Microsoft Teams, status Available, 3 new notifications"
        var longName = PanelNavigator(titles: [long], columns: 4)
        longName.setZones([.icons, .settings], rows: [], tiles: 0..<0)
        _ = longName.handle(.text("m"))
        _ = longName.handle(.tab)
        check(
            long.count > PanelNavigator.maxQueryLength && longName.query == long && longName.completion == nil,
            "a name longer than a typed query may be is filled in whole")
        _ = longName.handle(.tab)
        check(longName.focus == .settings, "so the next Tab moves on instead of filling again")

        var control = PanelNavigator(titles: ["Bell\u{7}", "Line\nBreak"], columns: 4)
        control.setZones([.icons, .settings], rows: [], tiles: 0..<0)
        _ = control.handle(.text("b"))
        check(control.completion == "ell", "control characters are not shown in grey")
        _ = control.handle(.tab)
        check(control.query == "Bell", "nor written into the field")
        _ = control.handle(.tab)
        check(control.focus == .settings, "and the next Tab moves on")
        _ = control.handle(.escape)
        _ = control.handle(.text("l"))
        check(control.completion == "ine Break", "a line break inside the name shows as a space")
        _ = control.handle(.tab)
        check(
            control.query == "Line Break" && control.completion == nil && control.selectedIndex == 1,
            "and is filled in as one, so the name still matches")
    }
}
