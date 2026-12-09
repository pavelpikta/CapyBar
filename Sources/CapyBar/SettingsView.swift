import AppKit
import CapyBarCore
import SwiftUI

struct SettingsSection: View {
    @Bindable var controller: CubbyController

    /// Up to ten apps the list shows them all; from eleven it scrolls, and the half row
    /// at the bottom says so.
    private static let maxListHeight = 10.5 * SettingsMetrics.rowHeight

    /// One page, in the order the keyboard goes: the apps, which are what people come
    /// here for, then the switches they come back to as tiles that show their state
    /// (like Control Center), then the rest in a card of rows. The page is as tall as its
    /// content, so a short app list leaves no gap above the version line, and it grows
    /// downwards, so the gear stays under the pointer. The order matches
    /// `CubbyController.settingsRows`.
    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
            apps
            // No title on screen: the tiles and the card say what they are. VoiceOver
            // still hears where the app list ends and the options begin.
            VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
                HStack(spacing: SettingsMetrics.tileSpacing) {
                    ForEach(CubbyController.OptionRow.tiles, id: \.self) { row in
                        tile(row)
                            .focusRing(controller.isFocused(row), cornerRadius: SettingsMetrics.cornerRadius)
                    }
                }
                moreOptions
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Options")
            // What macOS itself decides about the menu bar and about starting at login,
            // one click away: the last block, after CapyBar's own options.
            systemSettings
            HStack {
                HStack(spacing: 4) {
                    VersionLabel(showsUpdate: false)
                    Text("·").foregroundStyle(.tertiary).accessibilityHidden(true)
                    RepositoryLink()
                }
                Spacer()
                TipsButton(hotkey: controller.hotkey)
            }
            .padding(.horizontal, SettingsMetrics.inset)
        }
        .controlSize(.small)
    }

    private var systemSettings: some View {
        HStack(spacing: SettingsMetrics.tileSpacing) {
            SystemSettingsButton("Menu Bar", symbol: "switch.2") {
                controller.openMenuBarSettings()
            }
            .focusRing(controller.isFocused(.menuBarSettings), cornerRadius: SettingsMetrics.cornerRadius)
            .help("Open Menu Bar settings, where macOS shows or hides its own items")
            SystemSettingsButton("Login Items", symbol: "list.bullet") {
                LoginItem.openSystemSettings()
            }
            .focusRing(controller.isFocused(.loginItemsSettings), cornerRadius: SettingsMetrics.cornerRadius)
            .help("Open Login Items settings, where macOS lists what starts at login")
        }
    }

    private var moreOptions: some View {
        Card {
            ShortcutRow(controller: controller)
                .keyboardFocus(controller.isFocused(.shortcut))
            CardDivider(isHidden: controller.isFocused(.shortcut) || controller.isFocused(.showsNotRunningApps))
            SwitchRow("Keep apps that aren’t running", isOn: $controller.showsNotRunningApps)
                .keyboardFocus(controller.isFocused(.showsNotRunningApps))
                .help("Keep hidden apps that aren’t running in this panel, greyed out; click one to open it")
            CardDivider(isHidden: controller.isFocused(.showsNotRunningApps) || controller.isFocused(.openAtLogin))
            SwitchRow("Open at login", isOn: openAtLogin)
                .keyboardFocus(controller.isFocused(.openAtLogin))
                .disabled(!controller.canHide)
                .help(
                    controller.canHide
                        ? String(
                            localized: "Start CapyBar when you log in, so hidden icons stay hidden after a restart")
                        : String(localized: "Available once CapyBar is in the Applications folder"))
            if controller.loginItemNeedsApproval {
                HStack(spacing: 4) {
                    Text("Allow CapyBar in Login Items to finish.")
                        .foregroundStyle(.secondary)
                    Button("Open Settings…") { LoginItem.openSystemSettings() }
                        .buttonStyle(.link)
                }
                .font(.caption)
                .padding(.vertical, 4)
                .keyboardFocus(controller.isFocused(.loginApproval))
            }
        }
    }

    /// One of `OptionRow.tiles`.
    @ViewBuilder
    private func tile(_ row: CubbyController.OptionRow) -> some View {
        switch row {
        case .hideNewApps:
            OptionTile("Hide new apps", symbol: "eye.slash", isOn: $controller.hideNewApps)
                .help("Hide a newly installed app’s icon the first time it appears")
        case .vpnStatus:
            OptionTile("VPN status", symbol: "checkmark.shield", isOn: $controller.showsVPNStatus)
                .help(
                    """
                    Add a shield to the capybara while a VPN is connected, and a row under the \
                    icons that opens the VPN app’s menu. CapyBar reads this from macOS; nothing is sent.
                    """)
        case .checksForUpdates:
            // It checks and points to the download, it never installs: hence "check" and a
            // refresh arrow, not a download arrow. It only shows the setting: a newer
            // version is the panel's update row, so a click here always does the same thing.
            OptionTile("Update check", symbol: "arrow.triangle.2.circlepath", isOn: checksForUpdates)
                .help(
                    """
                    Check for a new version once a day: CapyBar downloads a small file from GitHub \
                    with the newest version number. Nothing about you or your apps is sent.
                    """)
        case .shortcut, .showsNotRunningApps, .openAtLogin, .loginApproval, .menuBarSettings, .loginItemsSettings:
            EmptyView()
        }
    }

    private var openAtLogin: Binding<Bool> {
        Binding(
            get: { controller.opensAtLogin },
            set: { controller.setOpensAtLogin($0) }
        )
    }

    private var checksForUpdates: Binding<Bool> {
        Binding(
            get: { Updater.shared.checksAutomatically },
            set: { Updater.shared.checksAutomatically = $0 }
        )
    }

    /// A switch alone does not say whether on means shown or hidden, so the column is
    /// named, the way System Settings names its columns.
    private var apps: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.headerSpacing) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader("Menu bar icons")
                Spacer()
                if !controller.appEntries.isEmpty {
                    // Centred over the switches below.
                    Text("Hide")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: SettingsMetrics.switchWidth)
                        .padding(.trailing, SettingsMetrics.inset)
                        .accessibilityHidden(true)
                }
            }
            Card { appList }
        }
    }

    @ViewBuilder private var appList: some View {
        if controller.appEntries.isEmpty {
            Text(controller.isScanning ? "Looking for icons…" : "No other icons in the menu bar.")
                .foregroundStyle(.secondary)
                .frame(minHeight: SettingsMetrics.rowHeight)
        } else {
            // A List, not a ScrollView: only List gives native drag-to-reorder on macOS.
            // It does not size to its content, so its height is set from the row count.
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(controller.appEntries.enumerated()), id: \.element.id) { position, entry in
                        AppRow(
                            entry: entry, isHidden: hiddenBinding(for: entry.bundleID),
                            // Like a selected row in a system list, the plate has no
                            // hairline through it above or below.
                            showsSeparator: position > 0 && !isFocusedApp(position)
                                && !isFocusedApp(position - 1),
                            isFocused: isFocusedApp(position))
                    }
                    .onMove(perform: controller.moveApps)
                }
                // The keyboard's row stays in sight in a long list.
                .onChange(of: controller.focusedSettingsRowID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, SettingsMetrics.rowHeight)
            // A macOS List insets every cell by its table's intercell spacing (8 pt
            // leading, 9 pt trailing) whatever the row insets say. Undone here, so the
            // switches line up with "Hide" and with the card under the list.
            .padding(.leading, -8)
            .padding(.trailing, -9)
            .frame(
                height: min(CGFloat(controller.appEntries.count) * SettingsMetrics.rowHeight, Self.maxListHeight)
            )
        }
    }

    private func isFocusedApp(_ position: Int) -> Bool {
        controller.appEntries.indices.contains(position) && controller.isFocused(controller.appEntries[position])
    }

    private func hiddenBinding(for bundleID: String) -> Binding<Bool> {
        Binding(
            get: { controller.hidden.contains(bundleID) },
            set: { controller.setHidden($0, for: bundleID) }
        )
    }
}

private struct AppRow: View {
    let entry: CubbyController.AppEntry
    @Binding var isHidden: Bool
    let showsSeparator: Bool
    let isFocused: Bool

    private static let handleWidth: CGFloat = 12
    private static let iconSize: CGFloat = 20
    private static let spacing: CGFloat = 8

    var body: some View {
        // The column title "Hide" is only drawn, so the switch names the action itself.
        SwitchRow("Hide \(entry.name)", hint: entry.isRunning ? nil : "Not running", isOn: $isHidden) {
            Image(systemName: "line.3.horizontal")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .frame(width: Self.handleWidth)
                .help("Drag to reorder")
            ItemIcon(icon: entry.icon, isRunning: entry.isRunning, size: Self.iconSize)
            Text(entry.name)
                .lineLimit(1)
                .foregroundStyle(entry.isRunning ? .primary : .secondary)
            if !entry.isRunning {
                Text("Not running")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .keyboardFocus(isFocused)
        .help(help)
        // Drawn here rather than by the List, so it starts at the name like in Apple's
        // lists with icons, and moves with its row while dragging.
        .overlay(alignment: .top) {
            if showsSeparator {
                Divider().padding(.leading, Self.handleWidth + Self.iconSize + 2 * Self.spacing)
            }
        }
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }

    private var help: String {
        guard entry.isRunning else {
            return String(localized: "Not running. Its icon stays hidden next time it starts; turn off to forget it.")
        }
        return isHidden ? String(localized: "Hidden in CapyBar") : String(localized: "Shown in the menu bar")
    }
}

/// "GitHub" next to the version: as quiet as the version itself, underlined on hover.
/// Opens in the browser, so CapyBar itself makes no request.
private struct RepositoryLink: View {
    @State private var isHovered = false

    var body: some View {
        Button("GitHub") { NSWorkspace.shared.open(UpdateCheck.repositoryURL) }
            .buttonStyle(.plain)
            .font(.caption2)
            .foregroundStyle(isHovered ? .secondary : .tertiary)
            .underline(isHovered)
            .onHover { isHovered = $0 }
            .help("Open CapyBar on GitHub")
            .accessibilityAddTraits(.isLink)
    }
}

/// A "?" that lists what the keyboard and the right-click menu can do. Help lives here,
/// out of the way, instead of hints in the panel itself.
private struct TipsButton: View {
    let hotkey: KeyCombo?
    @State private var isShown = false

    var body: some View {
        Button {
            isShown.toggle()
        } label: {
            Image(systemName: "questionmark.circle")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .focusable(false)
        .help("Help")
        .accessibilityLabel("Help")
        .popover(isPresented: $isShown, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                group("Keys") {
                    if let hotkey { tip(Text(verbatim: hotkey.displayString), "Open CapyBar") }
                    tip(Text("Type or ⌘F"), "Search")
                    tip(Text(verbatim: "← → ↑ ↓"), "Move around the panel")
                    tip(Text("Return"), "Open an icon’s menu")
                    tip(Text("Esc"), "Clear search / Close")
                }
                group("Right-click") {
                    tip(Text("An app icon"), "Same as in the menu bar")
                    tip(Text("The capybara"), "Show All Icons and more")
                }
                VStack(alignment: .leading, spacing: 4) {
                    note("Return or Space presses. Tab finishes the name you’re typing, then jumps to the next part.")
                    if hotkey == nil {
                        note("Set a keyboard shortcut in settings to open CapyBar from any app.")
                    }
                }
            }
            .font(.callout)
            .padding(12)
            .frame(width: 300, alignment: .leading)
        }
    }

    /// A heading and its own grid, so each group sizes its key column to its own keys
    /// and everything starts at the same left edge.
    private func group(_ title: LocalizedStringResource, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                rows()
            }
        }
    }

    private func tip(_ keys: Text, _ text: LocalizedStringResource) -> some View {
        GridRow {
            keys
                .foregroundStyle(.secondary)
            Text(text)
        }
    }

    private func note(_ text: LocalizedStringResource) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The global shortcut, recorded in place like in System Settings: click the key box,
/// press the keys. Escape cancels, Delete removes it.
private struct ShortcutRow: View {
    let controller: CubbyController
    @State private var monitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text("Keyboard shortcut")
                Spacer(minLength: 8)
                keyBox
            }
            .frame(minHeight: SettingsMetrics.rowHeight)
            if let problem = controller.hotkeyProblem {
                Text(verbatim: problem)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .help("Opens CapyBar from any app. Click the box, then press the keys.")
        .onChange(of: controller.isRecordingHotkey) { _, isRecording in
            isRecording ? startRecording() : stopRecording()
        }
        .onDisappear {
            // Settings close together with the panel, possibly before onChange runs:
            // never leave the monitor swallowing keys.
            stopRecording()
            controller.isRecordingHotkey = false
        }
    }

    private var keyBox: some View {
        HStack(spacing: 2) {
            Text(title)
                .foregroundStyle(controller.hotkey == nil || controller.isRecordingHotkey ? .secondary : .primary)
                .lineLimit(1)
            if controller.hotkey != nil, !controller.isRecordingHotkey {
                Button {
                    controller.setHotkey(nil)
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .help("Remove shortcut")
                .accessibilityLabel("Remove shortcut")
            }
        }
        .padding(.horizontal, 6)
        .frame(minWidth: 64, minHeight: 18)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(controller.isRecordingHotkey ? Color.accentColor : Color.primary.opacity(0.15))
        )
        .contentShape(Rectangle())
        .onTapGesture { controller.isRecordingHotkey.toggle() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Keyboard shortcut")
        .accessibilityValue(title)
        .accessibilityAddTraits(.isButton)
    }

    private var title: String {
        if controller.isRecordingHotkey { return String(localized: "Press keys…") }
        return controller.hotkey?.displayString ?? String(localized: "Record")
    }

    private func startRecording() {
        controller.takeKeyboard?()
        stopRecording()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            switch event.keyCode {
            case KeyCombo.KeyCode.escape where flags.isEmpty:
                controller.isRecordingHotkey = false
            case KeyCombo.KeyCode.delete where flags.isEmpty, KeyCombo.KeyCode.forwardDelete where flags.isEmpty:
                controller.setHotkey(nil)
            default:
                // A plain letter would fire while typing anywhere: wait for a real shortcut.
                guard let combo = KeyCombo(event: event) else {
                    NSSound.beep()
                    return nil
                }
                controller.setHotkey(combo)
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// A rounded box like the grouped forms in System Settings.
private struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .padding(.horizontal, SettingsMetrics.inset)
        .background(
            Color.primary.opacity(SettingsMetrics.cardFill),
            in: RoundedRectangle(cornerRadius: SettingsMetrics.cornerRadius))
    }
}

/// A switch drawn as a tile, like a module of Control Center on the Mac: a circle filled
/// while it is on with its state beside it, and its name under them, all from the left.
private struct OptionTile: View {
    let name: LocalizedStringResource
    let symbol: String
    @Binding var isOn: Bool

    private static let circle: CGFloat = 26
    /// A line of text keeps room under its glyphs, so the bottom inset is a point less
    /// than the top one for the two to look the same.
    private static let bottomInset = SettingsMetrics.inset - 1
    /// How far a caption may shrink before it is cut, in a narrow panel.
    private static let minimumScale: CGFloat = 0.85

    init(_ name: LocalizedStringResource, symbol: String, isOn: Binding<Bool>) {
        self.name = name
        self.symbol = symbol
        _isOn = isOn
    }

    private var state: String { isOn ? String(localized: "On") : String(localized: "Off") }

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                        .frame(width: Self.circle, height: Self.circle)
                        .background(isOn ? Color.accentColor : Color.primary.opacity(0.08), in: Circle())
                    Text(verbatim: state)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(Self.minimumScale)
                }
                Text(name)
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(Self.minimumScale)
            }
            .padding(.horizontal, SettingsMetrics.inset)
            .padding(.top, SettingsMetrics.inset)
            .padding(.bottom, Self.bottomInset)
        }
        .buttonStyle(TileButtonStyle())
        .focusable(false)
        // Labelled on the button itself: `.accessibilityElement(children: .ignore)` would
        // put a new element in its place that VoiceOver cannot press.
        .accessibilityLabel(name)
        .accessibilityValue(state)
        .accessibilityAddTraits(.isToggle)
    }
}

/// The look of a tile: its label on a grey rounded shape as wide as it may grow, a shade
/// darker under the pointer so it reads as something to click, and dimmed while the
/// mouse is down on it, as a system button does.
private struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Tile(configuration: configuration)
    }

    private struct Tile: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: SettingsMetrics.cornerRadius)
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(SettingsMetrics.cardFill + (isHovered ? 0.04 : 0)), in: shape)
                .contentShape(shape)
                .onHover { isHovered = $0 }
                .opacity(configuration.isPressed ? 0.6 : 1)
        }
    }
}

/// Spacing on a 4 pt grid, after the panels Apple opens from the menu bar (Wi-Fi,
/// Bluetooth): titles, card content and the footer all start at the same inset.
private enum SettingsMetrics {
    /// From a card's edge to its content; titles and the footer line up with it.
    static let inset: CGFloat = 8
    static let rowHeight: CGFloat = 28
    /// A mini switch's frame, measured on macOS 27.
    static let switchWidth: CGFloat = 36
    /// Between a section title and its card.
    static let headerSpacing: CGFloat = 6
    /// Between sections, and above the footer.
    static let sectionSpacing: CGFloat = 14
    /// Between the option tiles.
    static let tileSpacing: CGFloat = 6
    /// Cards and tiles alike, so the two shapes side by side line up.
    static let cornerRadius: CGFloat = 8
    /// The grey of cards and tiles, as an opacity of the text colour.
    static let cardFill = 0.05
}

/// A section title above a card, small, bold and grey like in the Wi-Fi and Bluetooth
/// menus: a panel under the menu bar, not a Settings window.
private struct SectionHeader: View {
    let title: LocalizedStringResource

    init(_ title: LocalizedStringResource) { self.title = title }

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, SettingsMetrics.inset)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A button that opens a page of System Settings, shaped like the option tiles: the
/// page's own icon from the Settings sidebar (a white symbol on grey, as both pages draw
/// it there; never the accent colour, which on a tile means "on"), its name, and an arrow
/// that says it leaves CapyBar. Opening System Settings makes no request.
private struct SystemSettingsButton: View {
    let name: LocalizedStringResource
    let symbol: String
    let action: () -> Void

    private static let iconSize: CGFloat = 16

    init(_ name: LocalizedStringResource, symbol: String, action: @escaping () -> Void) {
        self.name = name
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: Self.iconSize, height: Self.iconSize)
                    .background(Color(nsColor: .systemGray), in: RoundedRectangle(cornerRadius: 4))
                Text(name)
                    .font(.caption)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, SettingsMetrics.inset)
            .padding(.vertical, 6)
        }
        .buttonStyle(TileButtonStyle())
        .focusable(false)
        .accessibilityLabel(Text("\(String(localized: name)) settings"))
        .accessibilityAddTraits(.isLink)
    }
}

extension View {
    /// The keyboard's ring around a tile: 3 pt outside the shape, its corners
    /// following the shape's `cornerRadius`.
    func focusRing(_ isShown: Bool, cornerRadius: CGFloat) -> some View {
        overlay {
            if isShown {
                RoundedRectangle(cornerRadius: cornerRadius + 3)
                    .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 2)
                    .padding(-3)
                    .allowsHitTesting(false)
            }
        }
    }

    /// The settings row the keyboard chose: the accent plate of a selected icon,
    /// 2 pt inside the card on every side, its corners following the card's.
    func keyboardFocus(_ isFocused: Bool) -> some View {
        background {
            if isFocused {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.accentColor.opacity(0.3))
                    .padding(.horizontal, 2 - SettingsMetrics.inset)
                    .padding(.vertical, 2)
            }
        }
    }
}

/// Hairline between rows of one card.
/// Hidden (but keeping its place) next to the keyboard's row, as in a system list.
private struct CardDivider: View {
    var isHidden = false

    var body: some View {
        Divider().opacity(isHidden ? 0 : 1)
    }
}

/// Label on the left, switch pinned to the right edge, so every switch lines up.
/// `name` is what VoiceOver reads for the switch, `hint` after a pause; the label beside
/// it is only drawn.
private struct SwitchRow<Label: View>: View {
    let name: LocalizedStringResource
    var hint: LocalizedStringResource?
    @Binding var isOn: Bool
    @ViewBuilder var label: Label

    init(
        _ name: LocalizedStringResource, hint: LocalizedStringResource? = nil, isOn: Binding<Bool>,
        @ViewBuilder label: () -> Label
    ) {
        self.name = name
        self.hint = hint
        _isOn = isOn
        self.label = label()
    }

    var body: some View {
        HStack(spacing: 8) {
            label.accessibilityHidden(true)
            Spacer(minLength: 8)
            // The section's controlSize does not reach a switch, and a full-size one is
            // taller than the 20 pt app icon beside it.
            Toggle(name, isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
                .accessibilityHint(hint.map { Text($0) } ?? Text(verbatim: ""))
        }
        .frame(minHeight: SettingsMetrics.rowHeight)
    }
}

extension SwitchRow where Label == Text {
    /// A row whose label is just its name.
    init(_ name: LocalizedStringResource, isOn: Binding<Bool>) {
        self.init(name, isOn: isOn) { Text(name) }
    }
}
