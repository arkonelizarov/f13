import F13Core
import SwiftUI

enum FooterIcon { case launch, update, quit }

struct PanelView: View {
    @ObservedObject var model: AppModel
    /// The footer icon under the pointer.
    @State var hovered: FooterIcon?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(FunctionKey.allCases) { KeyCap(model: model, key: $0) }
            }
            footer
        }
        .padding(14)
        .frame(width: 320)
        // Opaque, so the desktop does not show through (also in screenshots).
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
    }

    /// Two lines that never change height.
    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(hint).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var title: String {
        if let key = model.waiting { return "Press a key for \(key.name)" }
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

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    private var footer: some View {
        HStack(spacing: 14) {
            Spacer()
                .overlay(alignment: .trailing) { tip }
            IconToggle(isOn: Binding(get: { model.autoLaunch }, set: { model.setAutoLaunch($0) }), icon: "play.circle", name: "Auto-launch")
                .onHover { hover(.launch, $0) }
            IconToggle(isOn: $model.autoUpdate, icon: "checkmark.icloud", name: "Auto-update")
                .accessibilityHint("Version \(version)")
                .onHover { hover(.update, $0) }
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .onHover { hover(.quit, $0) }
                .accessibilityLabel("Quit F13")
        }
        .font(.system(size: 13, weight: .medium))
        .onDisappear { hovered = nil }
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
        case .launch: "Auto-launch \(model.autoLaunch ? "on" : "off")"
        case .update where model.autoUpdate && model.updateNote != nil: model.updateNote
        case .update: "Auto-update \(model.autoUpdate ? "on" : "off") · \(version)"
        case .quit: "Quit"
        case nil: nil
        }
    }

    private func hover(_ icon: FooterIcon, _ inside: Bool) {
        if inside { hovered = icon } else if hovered == icon { hovered = nil }
    }
}

/// A small icon that is tinted when on.
private struct IconToggle: View {
    @Binding var isOn: Bool
    let icon: String
    let name: String

    var body: some View {
        Button { isOn.toggle() } label: { Image(systemName: icon) }
            .buttonStyle(.borderless)
            .foregroundStyle(isOn ? Color.accentColor : .secondary.opacity(0.6))
            .accessibilityLabel(name)
            .accessibilityValue(isOn ? "On" : "Off")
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
                    .minimumScaleFactor(0.8)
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
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Give \(source) its normal job back")
        }
    }
}
