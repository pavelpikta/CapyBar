import AppKit
import CapyBarCore
import SwiftUI

/// Just the icons, with the gear beside them; nothing else takes room. A search field
/// shows up above the icons only while searching, and one section of rows below them
/// only while there is something to show: a camera or microphone in use, the VPN, a
/// newer version. Settings open below,
/// so the gear never moves out from under the pointer. Keys are handled by
/// `StatusItemController` (an AppKit monitor) and `PanelNavigator`; this view only draws
/// their state.
struct PanelView: View {
    let controller: CubbyController
    /// Opens the entry's menu, or starts its app when it is not running.
    let open: (CubbyController.PanelEntry, Bool) -> Void
    let openVPN: () -> Void
    let openCapture: () -> Void
    /// Takes typing from the system's text input (`SearchInput`).
    let searchInput: SearchInput

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isReady {
                if isSearchFieldShown {
                    SearchField(controller: controller)
                }
                HStack(alignment: .panelFirstRow, spacing: PanelMetrics.gearSpacing) {
                    readyContent.frame(maxWidth: .infinity, alignment: .leading)
                    GearButton(controller: controller)
                }
                // One section under the icons, as in the system's Wi-Fi menu. It sits above
                // the notes, so a note coming or going never moves these rows.
                if hasRows {
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        if controller.capture.isActive {
                            CaptureRow(
                                capture: controller.capture, isFocused: controller.panelFocus == .capture,
                                open: openCapture
                            )
                            .disabled(controller.isBusy)
                        }
                        if let vpn = controller.vpn {
                            VPNRow(
                                vpn: vpn, canOpen: controller.canOpenVPNApp,
                                isFocused: controller.panelFocus == .vpn, open: openVPN
                            )
                            .disabled(controller.isBusy)
                        }
                        if let update = Updater.shared.available {
                            UpdateRow(version: update.version, isFocused: controller.panelFocus == .update) {
                                Updater.shared.openDownloadPage()
                            }
                        }
                    }
                }
                // What holds right now first, then the latest news (gone once the panel closes).
                ForEach(lines, id: \.self) { line in
                    Text(verbatim: line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if controller.canMoveToApplications, let message = controller.installMessage {
                    // Centred, the reason above the way out, like the Accessibility notice.
                    VStack(spacing: 8) {
                        Text(verbatim: message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Move to Applications") { controller.moveToApplications() }
                            .controlSize(.small)
                            .keyboardFocus(controller.panelFocus == .moveToApplications)
                            .help("Move CapyBar into the Applications folder and open it again from there")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                if controller.showsSettings {
                    Divider()
                    SettingsSection(controller: controller)
                }
            } else {
                notReadyContent
                VersionLabel().frame(maxWidth: .infinity)
            }
        }
        .padding(PanelMetrics.padding)
        .frame(width: PanelMetrics.width)
        .background(SearchInputHost(input: searchInput).accessibilityHidden(true))
    }

    private var isReady: Bool { controller.isReady }

    private var hasRows: Bool {
        controller.capture.isActive || controller.vpn != nil || Updater.shared.available != nil
    }

    private var lines: [String] {
        // With the move on offer, its row carries the install message.
        let install = controller.canMoveToApplications ? nil : controller.installMessage
        let problems = [install, controller.hidingProblem].compactMap { $0 }
        return problems
            + controller.notes.lines.filter { !problems.contains($0) && $0 != controller.installMessage }
    }

    private var isSearchFieldShown: Bool {
        !controller.isPaused && !controller.panelEntries.isEmpty && controller.navigator.isSearchFieldOpen
    }

    @ViewBuilder private var notReadyContent: some View {
        if !controller.isRestrictionAvailable {
            Notice(
                symbol: "exclamationmark.triangle",
                title: "This version of macOS isn’t supported",
                detail: "CapyBar works on macOS 27 only."
            )
        } else {
            Notice(
                symbol: "menubar.rectangle",
                title: "Allow CapyBar to hide icons",
                detail: "CapyBar needs Accessibility to find and open menu bar icons."
            ) {
                // The first click shows the system's request, which leads to the same place.
                Button("Open System Settings…") { controller.askForAccessibility() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder private var readyContent: some View {
        if controller.isPaused {
            // The way back sits right here; the way in is a secondary switch in settings.
            // One row, as tall as a row of icons, like "Choose Apps…" in an empty cubby.
            HStack(spacing: PanelMetrics.gearSpacing) {
                Text("All icons are showing.").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Hide Again") { controller.isPaused = false }
                    .controlSize(.small)
                    .keyboardFocus(controller.panelFocus == .resume)
                    .help("Hide the icons in CapyBar again")
            }
            .frame(minHeight: PanelMetrics.cell)
        } else if controller.panelEntries.isEmpty {
            EmptyCubby(controller: controller)
        } else {
            IconGrid(controller: controller, open: open)
        }
    }
}

/// Settings, beside the icons. While an icon opens, a small spinner takes the gear's
/// place in the same frame, so the panel keeps its size.
private struct GearButton: View {
    let controller: CubbyController

    var body: some View {
        Button {
            controller.showsSettings.toggle()
        } label: {
            glyph
                .frame(width: PanelMetrics.gearWidth, height: PanelMetrics.cell)
                // As wide as an icon's plate: the gear's own 20 pt would make a sliver.
                .background {
                    if isFocused {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.accentColor.opacity(0.3))
                            .padding(.horizontal, (PanelMetrics.gearWidth - PanelMetrics.cell) / 2)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .focusable(false)
        .help(controller.showsSettings ? "Close settings" : "Settings")
        .accessibilityLabel("Settings")
        .accessibilityValue(controller.showsSettings ? "Open" : "Closed")
    }

    /// Not for scanning: every open rescans, and a spinner that comes and goes with it
    /// would flicker. An empty cubby says "Looking for icons…" instead.
    @ViewBuilder private var glyph: some View {
        if controller.isBusy {
            ProgressView().controlSize(.small)
        } else {
            Image(systemName: "gearshape")
                .font(.system(size: 15))
                .symbolVariant(controller.showsSettings ? .fill : .none)
                .foregroundStyle(controller.showsSettings ? Color.accentColor : .secondary)
        }
    }

    /// The keyboard chose the gear: Return or Space opens or closes settings.
    private var isFocused: Bool { controller.panelFocus == .settings }
}

extension VerticalAlignment {
    private enum PanelFirstRow: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[.top] + PanelMetrics.cell / 2 }
    }

    /// The middle of the panel's first row: the first row of icons, or the first line of
    /// text. The gear sits on it.
    static let panelFirstRow = VerticalAlignment(PanelFirstRow.self)
}

extension View {
    /// Puts the middle of the text's first line level with the gear, so the gear never
    /// floats between a line of text and the button under it.
    func alignedWithGear() -> some View {
        let capHeight = NSFont.preferredFont(forTextStyle: .body).capHeight
        return alignmentGuide(.panelFirstRow) { $0[.firstTextBaseline] - capHeight / 2 }
    }
}

/// The hidden icons. The keyboard selection is drawn while the keyboard is in use, and
/// the icon under the pointer gets a faint plate.
private struct IconGrid: View {
    let controller: CubbyController
    let open: (CubbyController.PanelEntry, Bool) -> Void
    @State private var hovered: String?

    var body: some View {
        let entries = controller.visibleEntries
        if entries.isEmpty {
            Text("No matching icons")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 32)
        } else {
            FlowLayout(spacing: PanelMetrics.spacing) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { position, entry in
                    Button {
                        open(entry, false)
                    } label: {
                        ItemIcon(icon: entry.icon, isRunning: entry.isRunning)
                            .padding(PanelMetrics.iconPadding)
                            .background(plate(entry, at: position), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.borderless)
                    .focusable(false)
                    .disabled(controller.isBusy)
                    .onHover { isInside in
                        if isInside {
                            hovered = entry.id
                        } else if hovered == entry.id {
                            hovered = nil
                        }
                    }
                    // A right click (or Control-click) opens the item's own right-click menu,
                    // as it would in the menu bar.
                    .overlay(SecondaryClickCatcher { open(entry, true) })
                    .help(entry.isRunning ? entry.title : String(localized: "\(entry.title). Click to open it."))
                    .accessibilityLabel(entry.title)
                    // VoiceOver's "show menu" (VO-Shift-M) is its right click.
                    .accessibilityAction(.showMenu) { open(entry, true) }
                }
            }
        }
    }

    /// The keyboard selection (what Return opens) is accent; the pointer gets a neutral
    /// fill, so the two never look alike when they are on different icons.
    private func plate(_ entry: CubbyController.PanelEntry, at position: Int) -> Color {
        let navigator = controller.navigator
        if navigator.isOnIcons, navigator.selection == position { return .accentColor.opacity(0.3) }
        return hovered == entry.id && !controller.isBusy ? .primary.opacity(0.08) : .clear
    }
}

/// Takes right clicks and Control-clicks and lets every other click through to the view
/// below it. SwiftUI buttons on macOS ignore the right mouse button.
private struct SecondaryClickCatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }
    func updateNSView(_ view: CatcherView, context: Context) { view.action = action }

    final class CatcherView: NSView {
        var action: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, Self.isSecondary(event) else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) {}
        override func rightMouseUp(with event: NSEvent) { action?() }
        override func mouseDown(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) { action?() }

        static func isSecondary(_ event: NSEvent) -> Bool {
            switch event.type {
            case .rightMouseDown, .rightMouseUp: true
            case .leftMouseDown, .leftMouseUp: event.modifierFlags.contains(.control)
            default: false
            }
        }
    }
}

/// Whether a VPN is on, and a click away from the VPN app's menu, so its own icon can
/// stay in the cubby.
private struct VPNRow: View {
    let vpn: VPNStatus
    let canOpen: Bool
    let isFocused: Bool
    let open: () -> Void

    var body: some View {
        // A VPN built into macOS has no app to open: then it is only a label.
        if canOpen {
            Button(action: open) { row }
                .buttonStyle(.plain)
                .focusable(false)
                .help("Open the menu of \(vpn.name)")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(vpn.name), \(state)")
                .accessibilityAddTraits(.isButton)
        } else {
            row
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(vpn.name), \(state)")
        }
    }

    /// The glyph's circle fills with the accent while connected, as in the Wi-Fi menu.
    private var row: some View {
        PanelRow(
            symbol: vpn.isConnected ? "checkmark.shield.fill" : "shield.slash",
            symbolColor: vpn.isConnected ? .white : .secondary,
            circleColor: vpn.isConnected ? .accentColor : .primary.opacity(0.08),
            title: vpn.name,
            subtitle: state,
            trailingSymbol: canOpen ? "chevron.right" : nil,
            isFocused: isFocused)
    }

    private var state: String {
        vpn.isConnected ? String(localized: "Connected") : String(localized: "Not Connected")
    }
}

/// A camera or microphone in use, as macOS's green or orange pill says, which hiding
/// keeps out of the menu bar. A click opens the pill's own menu: the preview, video
/// effects and Mic Mode.
private struct CaptureRow: View {
    let capture: CaptureStatus
    let isFocused: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            PanelRow(
                symbol: capture.symbol,
                symbolColor: .white,
                circleColor: capture.dot.map { Color(nsColor: $0.color) } ?? .clear,
                title: capture.title,
                subtitle: String(localized: "In Use"),
                trailingSymbol: "chevron.right",
                isFocused: isFocused)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help("Open the menu for video effects and Mic Mode")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(capture.title), in use")
        .accessibilityAddTraits(.isButton)
    }
}

/// With nothing chosen yet, the next step is right here instead of behind the gear.
private struct EmptyCubby: View {
    let controller: CubbyController

    var body: some View {
        if controller.showsChooseApps {
            // One row, as tall as a row of icons, so the gear sits level with both.
            HStack(spacing: PanelMetrics.gearSpacing) {
                Text(verbatim: text).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Choose Apps…") { controller.showsSettings = true }
                    .controlSize(.small)
                    .keyboardFocus(controller.panelFocus == .chooseApps)
                    .help("Choose the apps to hide")
            }
            .frame(minHeight: PanelMetrics.cell)
        } else {
            Text(verbatim: text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .alignedWithGear()
        }
    }

    private var text: String {
        if controller.isScanning { return String(localized: "Looking for icons…") }
        if !controller.hidden.isEmpty { return String(localized: "None of the hidden apps are running right now.") }
        return controller.showsSettings
            ? String(localized: "Turn on the apps to hide below.")
            : String(localized: "Nothing hidden yet.")
    }
}

/// A newer version, a click from its download page. It stays while the update is
/// available and goes once the new version runs. Clicked as a whole like the VPN row,
/// and quiet, so it never competes with the icons.
private struct UpdateRow: View {
    let version: String
    let isFocused: Bool
    let download: () -> Void

    var body: some View {
        Button(action: download) {
            PanelRow(
                symbol: "arrow.down",
                symbolColor: .accentColor,
                circleColor: .accentColor.opacity(0.15),
                title: String(localized: "Update to \(version)"),
                subtitle: String(localized: "Opens the download page"),
                // It leaves for the browser.
                trailingSymbol: "arrow.up.right",
                isFocused: isFocused)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help("Open the download page on GitHub")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Update to CapyBar \(version)")
        .accessibilityHint("Opens the download page on GitHub")
        .accessibilityAddTraits(.isButton)
    }
}

/// A row under the icons, like a row of the system's Wi-Fi menu. The plate shows under
/// the pointer only when the row does something; Tab's focus gets the accent, like a
/// selected icon.
private struct PanelRow: View {
    let symbol: String
    let symbolColor: Color
    let circleColor: Color
    let title: String
    let subtitle: String
    let trailingSymbol: String?
    var isFocused = false
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(symbolColor)
                .frame(width: 24, height: 24)
                .background(circleColor, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(verbatim: subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let trailingSymbol {
                Image(systemName: trailingSymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: PanelMetrics.gearWidth)
            }
        }
        .padding(.vertical, 3)
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(plate)
                .padding(.horizontal, -6)
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }

    private var plate: Color {
        if isFocused { return .accentColor.opacity(0.3) }
        return .primary.opacity(trailingSymbol != nil && isHovered && isEnabled ? 0.08 : 0)
    }
}

struct VersionLabel: View {
    static let text = String(
        localized: "Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")")
    /// Off where the panel already shows the update row above.
    var showsUpdate = true

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: Self.text)
                .foregroundStyle(.tertiary)
                .textSelection(.enabled)
            if showsUpdate, let update = Updater.shared.available {
                Button("Update to \(update.version)") { Updater.shared.openDownloadPage() }
                    .buttonStyle(.link)
                    .help("Open the download page on GitHub")
            }
        }
        .font(.caption2)
    }
}

/// Shows the query only. Keys reach the panel through the key monitor, so arrow keys
/// keep moving through the icons.
private struct SearchField: View {
    let controller: CubbyController

    var body: some View {
        VStack(spacing: 8) {
            // `SearchInput.firstRect` works out where the text sits from this layout.
            HStack(spacing: SearchInput.fieldSpacing) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                HStack(spacing: 0) {
                    if !marked.isEmpty {
                        // What an input method is still composing, underlined as in any
                        // text field, after what is already typed.
                        Text("\(query)\(Text(marked).underline())")
                            .lineLimit(1)
                            .truncationMode(.head)
                            .layoutPriority(1)
                    } else if !query.isEmpty {
                        Text(query)
                            .lineLimit(1)
                            .truncationMode(.head)
                            // What was typed stays whole; the grey rest gives way first.
                            .layoutPriority(1)
                    }
                    // Next to the grey rest the caret takes no room and sits on the seam,
                    // so the name reads as one word and no gap looks like a typed space.
                    Caret(since: lastEdit, isActive: !controller.isRecordingHotkey)
                        .frame(width: completion == nil ? Caret.slot : 0)
                    if query.isEmpty && marked.isEmpty {
                        Text("Search").foregroundStyle(.tertiary)
                    } else if let completion {
                        // The rest of the selected icon's name, like Safari's address bar.
                        Text(completion)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // In the same column as the gear and the VPN chevron below it.
                Button {
                    controller.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .frame(width: PanelMetrics.gearWidth)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .focusable(false)
                .help("Clear (Esc)")
                .accessibilityLabel("Clear search")
                .opacity(query.isEmpty && marked.isEmpty ? 0 : 1)
                .disabled(query.isEmpty && marked.isEmpty)
            }
            .font(.body)
            Divider()
        }
        .transaction { $0.animation = nil }
        .onChange(of: query + marked) { lastEdit = Date() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search")
        .accessibilityValue(query + marked)
    }

    private var query: String { controller.navigator.query }
    private var marked: String { controller.navigator.markedText }
    private var completion: String? { query.isEmpty ? nil : controller.navigator.completion }
    @State private var lastEdit = Date()
}

/// Blinks like the system caret, solid again after each keystroke. Steady with Reduce
/// Motion; hidden (space kept) while keys go elsewhere.
private struct Caret: View {
    /// The last edit; the caret shows solid from here.
    let since: Date
    /// Typing reaches the field right now.
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !isActive {
            bar(isOn: false)
        } else if reduceMotion {
            bar(isOn: true)
        } else {
            TimelineView(.periodic(from: since, by: 0.5)) { context in
                // Rounded: the timeline's dates fall on the half seconds, and a tick that
                // came out a hair short must not count as the one before.
                let tick = Int((context.date.timeIntervalSince(since) / 0.5).rounded())
                bar(isOn: tick % 2 == 0)
            }
        }
    }

    private static let width: CGFloat = 1.5
    /// The room the caret takes between two texts: itself and a point on each side.
    static let slot = width + 2

    private func bar(isOn: Bool) -> some View {
        Rectangle()
            .fill(Color.accentColor)
            .frame(width: Self.width, height: 15)
            .opacity(isOn ? 1 : 0)
            .accessibilityHidden(true)
    }
}

private struct Notice<Action: View>: View {
    let symbol: String
    let title: LocalizedStringResource
    let detail: LocalizedStringResource
    @ViewBuilder var action: Action

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 26))
                .foregroundStyle(.secondary)
            // A long title would otherwise wrap left-aligned under the centred icon.
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            action.padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}

extension Notice where Action == EmptyView {
    init(symbol: String, title: LocalizedStringResource, detail: LocalizedStringResource) {
        self.init(symbol: symbol, title: title, detail: detail) { EmptyView() }
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, point) in arrange(subviews, width: bounds.width).origins.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                proposal: .unspecified
            )
        }
    }

    private func arrange(
        _ subviews: Subviews,
        width: CGFloat
    ) -> (origins: [CGPoint], width: CGFloat, height: CGFloat) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (origins, widest, y + rowHeight)
    }
}

/// The app's icon stands in for its menu bar icon: macOS 27 gives no way to get the
/// real one without recording the screen.
/// An app's icon, or a dashed placeholder; dimmed while the app isn't running.
struct ItemIcon: View {
    let icon: NSImage?
    var isRunning = true
    var size = PanelMetrics.icon

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: "app.dashed")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .grayscale(isRunning ? 0 : 1)
        .opacity(isRunning ? 1 : 0.5)
    }
}
