import F13Core
import SwiftUI

enum FooterButton { case claude, launch, update, quit }

struct PanelView: View {
    @ObservedObject var model: AppModel
    /// The footer button under the pointer.
    @State var hovered: FooterButton?
    /// The robot was just clicked: its tip stays away until the pointer leaves it and comes back, so as not to cover the line
    /// about connecting Claude.
    @State private var isRobotTipQuiet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(FunctionKey.allCases) { KeyCap(model: model, key: $0) }
            }
            if model.showsConnectHint { connect }
            footer
        }
        .padding(14)
        .frame(width: 320)
        // Escape. While F13 waits for a key, KeyCapture takes it first and only cancels the choice.
        .background { closing(.cancelAction) }
        .background { closing(KeyboardShortcut("w")) }
        // Opaque, so the desktop does not show through (also in screenshots).
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
    }

    private func closing(_ shortcut: KeyboardShortcut) -> some View {
        Button("") { model.closeWindow() }.keyboardShortcut(shortcut).opacity(0).accessibilityHidden(true)
    }

    /// Two lines that never change height.
    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(hint).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var title: String {
        if let key = model.waiting { return AppModel.prompt(key) }
        return switch model.inUse.count {
        case 0: "No extra keys yet"
        case 1: "1 extra key"
        default: "\(model.inUse.count) extra keys"
        }
    }

    private var hint: String {
        if let message = model.message { return message }
        return model.waiting == nil ? "Click one, then press the key that becomes it." : "Like Caps Lock or right ⌘. Esc to cancel."
    }

    /// Such as "1.0.0 (9)", the way Apple writes it.
    private var version: String { Build(info: Bundle.main.infoDictionary)?.description ?? "" }

    /// Right after Claude access is turned on: what to do next, just above the icons. The rest of the window stays as it is,
    /// and the window grows by its height.
    private var connect: some View {
        HStack(spacing: 8) {
            Text(ConnectHint.title).font(.callout)
            Spacer(minLength: 0)
            Button(ConnectHint.button) { model.openClaudeHelp() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityHint(ConnectHint.buttonHint)
        }
        .padding(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 6))
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .contain)
    }

    private var footer: some View {
        // The icons are 18 points wide and 16 apart; each takes clicks in 28 by 28.
        HStack(spacing: 6) {
            Spacer()
                .overlay(alignment: .trailing) { tip }
            button(.claude, model.claudeAccess ? .claudeOn : .claudeOff, isOn: model.claudeAccess) {
                isRobotTipQuiet = true
                model.setClaudeAccess(!model.claudeAccess)
            }
                .accessibilityLabel("Claude access")
                .accessibilityValue(model.claudeAccess ? "On" : "Off")
                .accessibilityHint(model.claudeAccess ? "Turn off Claude access." : "Turn on Claude access.")
            button(.launch, model.autoLaunch ? .launchOn : .launchOff, isOn: model.autoLaunch) { model.setAutoLaunch(!model.autoLaunch) }
                .accessibilityLabel("Auto-launch")
                .accessibilityValue(model.autoLaunch ? "On" : "Off")
            button(.update, model.autoUpdate ? .updateOn : .updateOff, isOn: model.autoUpdate) { model.autoUpdate.toggle() }
                .accessibilityLabel("Auto-update")
                .accessibilityValue(model.autoUpdate ? "On" : "Off")
                .accessibilityHint(model.autoUpdate ? model.updateNote ?? "Version \(version)" : "Version \(version)")
            button(.quit, .quit) { NSApp.terminate(nil) }
                .keyboardShortcut("q")
                .accessibilityLabel("Quit F13")
        }
        .padding(.trailing, -5)
        .frame(height: 15.5)
        // The pointer does not say goodbye when the window closes under it.
        .onChange(of: model.isOpen) { hovered = nil; isRobotTipQuiet = false }
    }

    private func button(_ name: FooterButton, _ icon: FooterIcon, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            icon.image
                .foregroundStyle(isOn ? Color.accentColor : .primary.opacity(hovered == name ? 1 : 0.68))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = name } else if hovered == name { hovered = nil }
            if !inside, name == .claude { isRobotTipQuiet = false }
        }
    }

    /// Shown at once, unlike the system tooltip, which waits. It uses the free space next to the icons, so it covers nothing.
    @ViewBuilder private var tip: some View {
        if let tipText {
            Text(tipText)
                .font(.caption)
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var tipText: String? {
        switch hovered {
        case .claude where isRobotTipQuiet: nil
        case .claude: model.claudeAccess ? "Claude access on" : "Turn on Claude access."
        case .launch: "Auto-launch \(model.autoLaunch ? "on" : "off")"
        case .update where model.autoUpdate && model.updateNote != nil: model.updateNote
        case .update: "Auto-update \(model.autoUpdate ? "on" : "off"), \(version)"
        case .quit: "Quit"
        case nil: nil
        }
    }
}

/// One function key. Lime when a key on the keyboard acts as it, with a cross that gives that key its normal job back.
private struct KeyCap: View {
    @ObservedObject var model: AppModel
    let key: FunctionKey

    private var names: [String] { (model.inUse[key] ?? []).map(SourceKey.name(of:)) }
    /// All names, for the tooltip and VoiceOver.
    private var source: String? { names.isEmpty ? nil : names.joined(separator: ", ") }
    /// What fits on the key. Another tool may have mapped several keys to the same one.
    private var caption: String { names.count > 1 ? "\(names.count) keys" : names.first ?? " " }
    private var isWaiting: Bool { model.waiting == key }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        Button { model.choose(key) } label: {
            VStack(spacing: 2) {
                Text(key.name).font(.system(size: 15, weight: .semibold, design: .rounded))
                Text(isWaiting ? "Press…" : caption)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .foregroundStyle(isLime ? Color.black : .primary)
            .background(isLime ? Color(nsColor: Logo.lime) : .primary.opacity(0.06), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(isWaiting ? 1 : 0.1), lineWidth: isWaiting ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) { cross }
        .contextMenu {
            if source != nil { Button("Remove") { model.release(key) } }
        }
        .help(names.count > 1 ? names.joined(separator: ", ") : [.f14, .f15].contains(key) ? "May also change the screen brightness" : "")
        .accessibilityLabel(key.name)
        .accessibilityValue(isWaiting ? "Waiting for a key" : source ?? "Free")
    }

    private var isLime: Bool { source != nil && !isWaiting }

    @ViewBuilder private var cross: some View {
        if let source, !isWaiting {
            Button { model.release(key) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.black.opacity(0.7))
                    .frame(width: 20, height: 20)
                    // Takes clicks a little outside the key too, and no more of the key itself, where a click chooses a new one.
                    .padding([.top, .trailing], 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .offset(x: 4, y: -4)
            .accessibilityLabel("Give \(source) its normal job back")
        }
    }
}
