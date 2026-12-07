import CapyBarCore
import CoreGraphics
import Foundation

/// Not actor-isolated: the real environment runs on the press queue, so this one
/// matches that shape and is used from one test at a time.
final class ScriptedEnvironment: PressEnvironment {
    var sameApp = true
    var drawn: DrawnItem? = DrawnItem(frame: CGRect(x: 900, y: 4, width: 30, height: 24))
    /// Results of successive AXPress calls: (success, seconds the call blocked).
    var axResults: [(Bool, TimeInterval)] = []
    /// Answers successive menu-window queries; gets (query number, timeout).
    var menuWindowScript: (Int, TimeInterval) -> Set<CGWindowID> = { _, _ in [] }
    var safePoint: CGPoint? = CGPoint(x: 915, y: 16)

    private(set) var axPresses = 0
    private(set) var clicks: [CGPoint] = []
    private(set) var secondaryClicks: [CGPoint] = []
    private(set) var closedWaits: [Set<CGWindowID>] = []
    private var menuQueries = 0

    func isSameApp(_ item: MenuBarItem) -> Bool { sameApp }
    func waitUntilDrawn(_ item: MenuBarItem) -> DrawnItem? { drawn }

    func axPress(_ drawn: DrawnItem) -> (success: Bool, elapsed: TimeInterval) {
        defer { axPresses += 1 }
        return axResults.indices.contains(axPresses) ? axResults[axPresses] : (true, 0.01)
    }

    func windowSnapshot(_ pid: pid_t) -> Set<CGWindowID> { [1, 2] }

    func menuWindows(
        _ pid: pid_t, anchor: CGRect, excluding: Set<CGWindowID>, timeout: TimeInterval
    )
        -> Set<CGWindowID>
    {
        defer { menuQueries += 1 }
        return menuWindowScript(menuQueries, timeout).subtracting(excluding)
    }

    func safeClickPoint(_ item: MenuBarItem) -> CGPoint? { safePoint }
    func click(at point: CGPoint, secondary: Bool) -> Bool {
        if secondary { secondaryClicks.append(point) } else { clicks.append(point) }
        return true
    }
    func waitUntilClosed(_ windows: Set<CGWindowID>, pid: pid_t) { closedWaits.append(windows) }
}

@MainActor
func presserTests() {
    let item = MenuBarItem(bundleID: "com.example.app", pid: 4242, index: 0, label: "Example")
    let menu: Set<CGWindowID> = [99]

    section("ItemPresser: basic outcomes")
    do {
        let env = ScriptedEnvironment()
        env.sameApp = false
        check(
            ItemPresser.run(item, preferred: .accessibility, env: env) == .notDrawn && env.axPresses == 0,
            "pid now belongs to another app: nothing is pressed")
    }
    do {
        let env = ScriptedEnvironment()
        env.drawn = nil
        check(
            ItemPresser.run(item, preferred: .accessibility, env: env) == .notDrawn && env.axPresses == 0,
            "item never drawn after reveal: nothing is pressed")
    }
    do {
        let env = ScriptedEnvironment()
        env.menuWindowScript = { query, _ in query == 0 ? menu : [] }
        let outcome = ItemPresser.run(item, preferred: .accessibility, env: env)
        check(outcome == .finished(.accessibility), "AXPress opens a popover: finished via Accessibility")
        check(env.closedWaits == [menu] && env.clicks.isEmpty, "waits for that popover to close, never clicks")
    }

    section("ItemPresser: menus that block AXPress")
    do {
        let env = ScriptedEnvironment()
        env.axResults = [(true, 2.0)]
        let outcome = ItemPresser.run(item, preferred: .accessibility, env: env)
        check(
            outcome == .finished(.accessibility) && env.clicks.isEmpty,
            "NSMenu tracked and closed (AXPress blocked 2 s): finished, no click")
    }
    do {
        let env = ScriptedEnvironment()
        env.axResults = [(false, 60.0)]
        env.menuWindowScript = { _, _ in menu }  // the menu is still open
        let outcome = ItemPresser.run(item, preferred: .accessibility, env: env)
        check(outcome == .finished(.accessibility), "menu open longer than the 60 s timeout: still finished")
        check(env.clicks.isEmpty, "and no click lands on the open menu (it would close it)")
        check(env.closedWaits == [menu], "waits for the user to close it")
    }
    do {
        let env = ScriptedEnvironment()
        env.axResults = [(false, 60.0)]
        let outcome = ItemPresser.run(item, preferred: .accessibility, env: env)
        check(
            outcome == .noResponse && env.clicks.isEmpty,
            "hung app (timeout, nothing on screen): no response, no click"
        )
    }
    do {
        let env = ScriptedEnvironment()
        env.axResults = [(true, 0.5)]
        env.menuWindowScript = { query, timeout in query == 0 && timeout <= 0.1 ? menu : [] }
        let outcome = ItemPresser.run(item, preferred: .accessibility, env: env)
        check(
            outcome == .finished(.accessibility) && env.closedWaits == [menu],
            "slow app opens a popover (AXPress 0.5 s): waits for the popover, not re-hidden early")
    }

    do {
        let env = ScriptedEnvironment()
        env.axResults = [(false, 0.5)]
        let outcome = ItemPresser.run(item, preferred: .accessibility, env: env)
        check(outcome == .noResponse, "slow AXPress failure with nothing on screen is not counted as success")
        check(env.clicks.isEmpty, "and is not followed by a second press")
    }

    section("ItemPresser: click fallback")
    do {
        let env = ScriptedEnvironment()
        env.menuWindowScript = { query, _ in query >= 2 ? menu : [] }  // opens only after the click
        let outcome = ItemPresser.run(item, preferred: .accessibility, env: env)
        check(outcome == .finished(.click), "app ignores AXPress: the click opens it")
        check(env.clicks == [CGPoint(x: 915, y: 16)], "exactly one click, at the safe point")
    }
    do {
        let env = ScriptedEnvironment()
        env.axResults = [(false, 0.01)]
        env.safePoint = nil
        let outcome = ItemPresser.run(item, preferred: .accessibility, env: env)
        check(
            outcome == .noResponse && env.clicks.isEmpty,
            "no safe point (frame outside the bar or someone else's UI under it): never clicks")
    }
    do {
        let env = ScriptedEnvironment()
        // Nothing during AXPress's own wait; the popover shows up just before the click.
        env.menuWindowScript = { query, _ in query == 1 ? menu : [] }
        let outcome = ItemPresser.run(item, preferred: .accessibility, env: env)
        check(
            outcome == .finished(.accessibility) && env.clicks.isEmpty,
            "late popover from AXPress is not toggled shut by a click")
    }
    do {
        let env = ScriptedEnvironment()
        env.menuWindowScript = { query, _ in query == 1 ? menu : [] }
        let outcome = ItemPresser.run(item, preferred: .click, env: env)
        check(outcome == .finished(.click) && env.axPresses == 0, "remembered method 'click' goes first")
    }
    do {
        let env = ScriptedEnvironment()
        env.menuWindowScript = { _, _ in [7] }  // some unrelated new window, visible from the start
        let outcome = ItemPresser.run(item, preferred: .click, env: env)
        check(env.clicks.count == 1, "remembered click: the first attempt is really made")
        check(outcome == .finished(.click), "the outcome belongs to that click, not to an earlier window")
    }
    do {
        let env = ScriptedEnvironment()
        env.menuWindowScript = { _, _ in [1] }  // only windows that already existed
        let outcome = ItemPresser.run(item, preferred: .accessibility, env: env)
        check(outcome == .noResponse, "windows that were open before the press do not count as its menu")
    }

    section("ItemPresser.isInMenuBar")
    let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let external = CGRect(x: 1512, y: -200, width: 1920, height: 1080)
    check(
        ItemPresser.isInMenuBar(CGRect(x: 900, y: 4, width: 30, height: 24), displays: [laptop]),
        "status item at the top of the display")
    check(
        ItemPresser.isInMenuBar(CGRect(x: 2000, y: -196, width: 30, height: 24), displays: [laptop, external]),
        "status item on a second display placed higher")
    check(
        !ItemPresser.isInMenuBar(CGRect(x: 900, y: 200, width: 30, height: 24), displays: [laptop]),
        "item-sized frame in the middle of the screen is refused")
    check(
        !ItemPresser.isInMenuBar(CGRect(x: 100, y: 0, width: 800, height: 600), displays: [laptop]),
        "window-sized frame is refused")
    check(
        !ItemPresser.isInMenuBar(CGRect(x: 900, y: 4, width: 0, height: 24), displays: [laptop]),
        "zero-size frame is refused")
    check(
        !ItemPresser.isInMenuBar(CGRect(x: 5000, y: 4, width: 30, height: 24), displays: [laptop]),
        "frame off every display is refused")

    section("ItemPresser.isItem")
    do {
        // MenuBarAgent's window (macOS 27.2): two groups wrap each app's button. "agent."
        // names are MenuBarAgent's own elements.
        let kids: [String: [String]] = [
            "agent.window": ["agent.outer", "agent.neighbourOuter"],
            "agent.outer": ["agent.inner"],
            "agent.inner": ["item"],
            "agent.neighbourOuter": ["agent.neighbourInner"],
            "agent.neighbourInner": ["neighbour"],
            "item": ["label"],
            "frontBar": ["item"],  // never true, but proves an app's element is not opened
        ]
        let parents = ["label": "item", "item": "extras"]
        var opened: [String] = []
        func isItem(_ hit: String) -> Bool {
            ItemPresser.isItem(
                hit: hit, item: "item",
                isAgent: { $0.hasPrefix("agent.") },
                parent: { parents[$0] },
                children: { node in
                    opened.append(node)
                    return kids[node] ?? []
                })
        }
        check(isItem("item"), "the item answering for itself")
        check(isItem("label"), "an element inside the item")
        check(isItem("agent.outer"), "MenuBarAgent's outer group wrapping the item")
        check(isItem("agent.inner"), "MenuBarAgent's inner group wrapping the item")
        check(
            !isItem("agent.neighbourOuter"),
            "a neighbour MenuBarAgent draws at a hidden item's old spot, however wide, is not the item")
        check(!isItem("agent.window"), "the whole bar is not the item, though the item is in it")
        opened = []
        check(
            !isItem("frontBar") && opened.isEmpty,
            "the front app's menu bar at a hidden item's spot is not the item, and is not opened")
        opened = []
        _ = isItem("agent.window")
        check(opened.allSatisfy { $0.hasPrefix("agent.") }, "only MenuBarAgent's own elements are opened")
    }

    section("FrameSettle")
    do {
        let a = CGRect(x: 1026, y: 4, width: 24, height: 24)
        let b = CGRect(x: 1000, y: 4, width: 24, height: 24)
        var settle = FrameSettle()
        check(!settle.read(a) && !settle.read(a) && settle.read(a), "three equal drawn reads in a row settle")

        settle = FrameSettle()
        check(!settle.read(b) && !settle.read(a) && !settle.read(a), "a frame still moving starts the count over")
        check(settle.read(a), "…and settles on the third equal read")

        settle = FrameSettle()
        _ = settle.read(a)
        _ = settle.read(a)
        settle.missed()
        check(!settle.read(a) && !settle.read(a), "a read where the item is not drawn starts the count over")
        check(settle.read(a), "…so three new equal reads are needed")
    }

    section("ItemPresser.isWithin")
    do {
        // label → static text → item → menu bar
        let parents = ["label": "text", "text": "item", "item": "bar"]
        let parent = { (name: String) in parents[name] }
        check(ItemPresser.isWithin("item", "item", parent: parent), "the item itself")
        check(ItemPresser.isWithin("text", "item", parent: parent), "a child of the item")
        check(ItemPresser.isWithin("label", "item", parent: parent), "a grandchild of the item")
        check(!ItemPresser.isWithin("label", "bar", parent: parent), "three levels up is too far")
        check(!ItemPresser.isWithin("bar", "item", parent: parent), "the item's parent is not inside it")
        check(!ItemPresser.isWithin("other", "item", parent: parent), "an element with no parents")
    }

    section("ItemPresser: right click")
    do {
        let env = ScriptedEnvironment()
        env.menuWindowScript = { query, _ in query == 0 ? menu : [] }
        let outcome = ItemPresser.run(item, preferred: .accessibility, secondary: true, env: env)
        check(outcome == .finished(.click), "a right click that opens a menu: finished")
        check(
            env.secondaryClicks.count == 1 && env.clicks.isEmpty && env.axPresses == 0,
            "only the right click is sent, no left press on top of its menu")
        check(env.closedWaits == [menu], "waits for the right-click menu to close")
    }
    do {
        let env = ScriptedEnvironment()
        // Nothing for the right click (query 0) nor the late look (query 1); AXPress opens it.
        env.menuWindowScript = { query, _ in query == 2 ? menu : [] }
        let outcome = ItemPresser.run(item, preferred: .accessibility, secondary: true, env: env)
        check(
            outcome == .finished(.accessibility) && env.secondaryClicks.count == 1 && env.axPresses == 1,
            "an app that ignores right clicks opens its menu the usual way")
    }
    do {
        let env = ScriptedEnvironment()
        env.safePoint = nil
        // Query 0 is the look for a late menu before AXPress, query 1 follows AXPress.
        env.menuWindowScript = { query, _ in query == 1 ? menu : [] }
        let outcome = ItemPresser.run(item, preferred: .accessibility, secondary: true, env: env)
        check(
            outcome == .finished(.accessibility) && env.secondaryClicks.isEmpty,
            "no safe point: no right click is posted, Accessibility opens it")
    }
    do {
        let env = ScriptedEnvironment()
        env.menuWindowScript = { query, _ in query == 1 ? menu : [] }
        let outcome = ItemPresser.run(item, preferred: .accessibility, secondary: true, env: env)
        check(
            outcome == .finished(.click) && env.axPresses == 0,
            "right-click menu that opens late is not pressed again on top")
    }
}
