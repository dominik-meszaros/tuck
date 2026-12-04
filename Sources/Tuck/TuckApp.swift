import SwiftUI
import AppKit
import Combine

/// Tuck hides menu bar icons without any permissions.
/// It places a thin divider in the menu bar. You ⌘-drag icons to the left of it. When Tuck "tucks",
/// the divider grows very wide, which pushes everything to its left off the edge of the screen.
/// Showing them again just shrinks the divider back. Nothing is quit, nothing is changed in other apps.
@main
struct TuckApp: App {
    @StateObject private var tuck: TuckModel
    init() {
        let t = TuckModel()
        _tuck = StateObject(wrappedValue: t)
        DispatchQueue.main.async { t.start() }
    }
    var body: some Scene {
        MenuBarExtra {
            TuckMenu(tuck: tuck)
        } label: {
            Image(nsImage: TuckGlyph.image(tucked: tuck.tucked))
        }
        .menuBarExtraStyle(.window)
    }
}

enum TuckTheme {
    static var accent: Color { DG.accent }
    static var ink: Color { DG.onAccent }
}

struct TuckSettings: Codable, Equatable {
    var autoRetuck = true
    var retuckSeconds = 10
    var tuckAtLaunch = true
    var showDivider = true
}

@MainActor
final class TuckModel: NSObject, ObservableObject {
    @Published private(set) var tucked = false
    @Published private(set) var dividerReady = false
    /// macOS 27: Tuck needs Accessibility to see where icons sit.
    @Published private(set) var needsAccess = false
    @Published private(set) var problem: String?
    @Published var settings: TuckSettings {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: "settings")
            applyDividerLook()
        }
    }
    @Published var onboarded: Bool { didSet { UserDefaults.standard.set(onboarded, forKey: "onboarded") } }
    /// Tuck once at launch, as soon as the divider exists.
    private var launchTuckDone = false

    func start() { launchTuckIfReady() }

    private func launchTuckIfReady() {
        guard !launchTuckDone, dividerReady, settings.tuckAtLaunch, onboarded else { return }
        launchTuckDone = true
        if !tucked { tuck() }
    }

    private var divider: NSStatusItem?
    private var hotKey: HotKey?
    private var retuckTimer: Timer?
    private var hold: MenuBar27.Hold?
    private var tuckGeneration = 0
    private var useNative: Bool { MenuBar27.isAvailable }

    /// Wide enough to push every icon to its left past the edge of the largest display.
    private let collapsedLength: CGFloat = 10_000
    private let shownLength: CGFloat = 14

    override init() {
        settings = (UserDefaults.standard.data(forKey: "settings")).flatMap { try? JSONDecoder().decode(TuckSettings.self, from: $0) } ?? TuckSettings()
        onboarded = UserDefaults.standard.bool(forKey: "onboarded")
        super.init()
        hotKey = HotKey(.init(keyCode: 0x11 /* T */, modifiers: [.control, .command])) { [weak self] in
            Task { @MainActor in self?.toggle() }
        }
        // Create the divider after the menu bar extra exists, so it lands to the left of Tuck's own icon.
        // macOS then remembers wherever the user drags it (autosaveName).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.makeDivider() }
    }

    private func makeDivider() {
        let item = NSStatusBar.system.statusItem(withLength: shownLength)
        item.autosaveName = "app.desktopgoods.tuck.divider"
        item.behavior = []   // can't be removed by dragging it out of the bar
        if let b = item.button {
            b.target = self
            b.action = #selector(dividerClicked)
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
            b.toolTip = "Tuck: icons left of this line get tucked away. Hold ⌘ and drag icons to move them."
        }
        divider = item
        dividerReady = true
        applyDividerLook()
        launchTuckIfReady()
    }

    @objc private func dividerClicked() { toggle() }

    private func applyDividerLook() {
        guard let b = divider?.button else { return }
        b.image = (tucked || !settings.showDivider) ? nil : TuckGlyph.divider()
        b.appearsDisabled = false
    }

    var canTuck: Bool { true }

    func toggle() { tucked ? show() : tuck() }

    func tuck() {
        guard canTuck else { NSApp.activate(ignoringOtherApps: true); return }
        guard let divider else { return }
        retuckTimer?.invalidate()
        if useNative { tuckNative(divider); return }
        tucked = true
        divider.length = collapsedLength
        applyDividerLook()
    }

    /// macOS 27: keep the apps right of the divider, macOS hides the rest.
    private func tuckNative(_ divider: NSStatusItem) {
        guard MenuBar27.hasAccessibility else {
            needsAccess = true
            MenuBar27.requestAccessibility()
            return
        }
        needsAccess = false
        // macOS 27 hides apps run from outside an Applications folder even when they're allowed,
        // Tuck's own line included, which would leave no way to show icons again.
        let path = Bundle.main.bundlePath
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/") else {
            problem = "Move Tuck to your Applications folder, then open it again. macOS 27 only lets apps there hide icons."
            return
        }
        guard let frame = divider.button?.window?.frame else { return }
        tuckGeneration += 1
        let gen = tuckGeneration
        tucked = true
        applyDividerLook()
        MenuBar27.visibleBundles(dividerFrame: frame, own: Bundle.main.bundleIdentifier) { [weak self] keep in
            guard let self, gen == self.tuckGeneration, self.tucked else { return }
            MenuBar27.hide(keeping: keep) { [weak self] newHold, error in
                guard let self else { return }
                guard gen == self.tuckGeneration, self.tucked else { newHold?.invalidate(); return }
                self.hold?.invalidate()
                self.hold = newHold
                self.problem = error.map { "Couldn't tuck on this macOS: \($0)" }
                if newHold == nil { self.tucked = false; self.applyDividerLook() }
            }
        }
    }

    /// Re-check after the person grants Accessibility in System Settings.
    func recheckAccess() { if needsAccess, MenuBar27.hasAccessibility { needsAccess = false; tuck() } }

    func show() {
        guard let divider else { return }
        tucked = false
        tuckGeneration += 1
        hold?.invalidate(); hold = nil
        divider.length = shownLength
        applyDividerLook()
        DG.haptic(.alignment)
        retuckTimer?.invalidate()
        if settings.autoRetuck, onboarded {
            retuckTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(settings.retuckSeconds), repeats: false) { [weak self] _ in
                Task { @MainActor in self?.tuck() }
            }
        }
    }

    /// While the user is arranging icons, keep everything visible and the divider obvious.
    func beginArranging() {
        retuckTimer?.invalidate()
        if tucked { tucked = false; tuckGeneration += 1; hold?.invalidate(); hold = nil; divider?.length = shownLength }
        settings.showDivider = true; applyDividerLook()
    }
}

// MARK: - Glyphs

enum TuckGlyph {
    /// Tuck's own icon: a bar with three dots underneath. Dots fade when tucked.
    static func image(tucked: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 16, height: 14), flipped: true) { _ in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 1, y: 2, width: 14, height: 3), xRadius: 1.5, yRadius: 1.5).fill()
            for i in 0..<3 {
                let a: CGFloat = tucked ? (i == 0 ? 1 : 0.35) : 1
                NSColor.black.withAlphaComponent(a).setFill()
                NSBezierPath(roundedRect: NSRect(x: 1 + CGFloat(i) * 5.5, y: 8, width: 3, height: 3), xRadius: 0.8, yRadius: 0.8).fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    static func divider() -> NSImage {
        let img = NSImage(size: NSSize(width: 6, height: 16), flipped: false) { _ in
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: NSRect(x: 2, y: 2, width: 2, height: 12), xRadius: 1, yRadius: 1).fill()
            return true
        }
        img.isTemplate = true
        return img
    }
}

// MARK: - Menu

struct TuckMenu: View {
    @ObservedObject var tuck: TuckModel
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Group {
                if tuck.needsAccess { accessNotice }
                if let p = tuck.problem { Text(p).font(DG.sans(11)).foregroundStyle(DG.danger).fixedSize(horizontal: false, vertical: true) }
                if !tuck.onboarded { setup.transition(.opacity) } else { hero.transition(.opacity) }
                if tuck.onboarded {
                    SectionLabel("Behaviour").padding(.horizontal, -8)
                    Toggle(isOn: $tuck.settings.autoRetuck) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Tuck again after \(tuck.settings.retuckSeconds) seconds").font(DG.sans(13))
                            Text("So the bar never stays crowded").font(DG.sans(11)).foregroundStyle(DG.mute)
                        }
                    }.toggleStyle(TuckToggleStyle())
                    if tuck.settings.autoRetuck {
                        HStack(spacing: 6) {
                            ForEach([5, 10, 30, 60], id: \.self) { s in
                                Button("\(s)s") { tuck.settings.retuckSeconds = s }
                                    .buttonStyle(TuckPill(selected: tuck.settings.retuckSeconds == s))
                            }
                        }
                    }
                    Toggle(isOn: $tuck.settings.tuckAtLaunch) {
                        Text("Tuck when your Mac starts").font(DG.sans(13))
                    }.toggleStyle(TuckToggleStyle())
                    Toggle(isOn: $tuck.settings.showDivider) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Show the divider").font(DG.sans(13))
                            Text("The thin line that marks where tucked icons start").font(DG.sans(11)).foregroundStyle(DG.mute)
                        }
                    }.toggleStyle(TuckToggleStyle())
                    Button("Rearrange icons") { withAnimation(DG.Motion.open) { tuck.beginArranging(); tuck.onboarded = false } }
                        .buttonStyle(DGLinkStyle()).padding(.horizontal, -6)
                }
            }
            TuckFooter()
        }
        .padding(16).frame(width: 336)
        .dgPanel()
        .animation(DG.Motion.pick(DG.Motion.open, reduce: reduce), value: tuck.onboarded)
    }

    /// macOS 27 only: Tuck can't see icon positions without Accessibility.
    private var accessNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("One permission for macOS 27").font(DG.sans(13, .semibold))
            Text("macOS 27 changed the menu bar. To know which icons sit left of the line, Tuck needs Accessibility. It only reads icon positions.")
                .font(DG.sans(12)).foregroundStyle(DG.sub).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Open Settings") { MenuBar27.openAccessibilitySettings() }.buttonStyle(TuckButtonStyle())
                Button("I've allowed it") { tuck.recheckAccess() }.buttonStyle(DGButtonStyle(.secondary))
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(TuckTheme.accent.opacity(0.35), lineWidth: 1))
    }

    private var header: some View {
        HStack(spacing: 10) {
            AppGlyphTile(size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text("Tuck").font(DG.sans(14, .semibold))
                Text(tuck.tucked ? "Your menu bar is tidy" : "Tucked icons are showing").font(DG.sans(11)).foregroundStyle(DG.mute)
                    .contentTransition(.opacity)
            }
            Spacer()
            if tuck.tucked { TuckChip(text: "Tidy") }
            else { Chip("Showing") }
        }
    }

    /// The big lime card: one obvious action.
    private var hero: some View {
        Button { withAnimation(DG.Motion.pick(DG.Motion.select, reduce: reduce)) { tuck.toggle() } } label: {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tuck.tucked ? "ICONS TUCKED" : "ICONS SHOWING").font(DG.mono(10, .semibold)).foregroundStyle(TuckTheme.ink.opacity(0.7))
                    Text(tuck.tucked ? "Show all" : "Tuck away").font(DG.sans(28, .bold)).foregroundStyle(TuckTheme.ink)
                        .contentTransition(.opacity)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("or click the line").font(DG.sans(11, .medium)).foregroundStyle(TuckTheme.ink.opacity(0.7))
                    Text("⌃⌘T").font(DG.mono(11)).foregroundStyle(TuckTheme.ink)
                        .padding(.horizontal, 6).frame(height: 20)
                        .background(TuckTheme.ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            .padding(14)
            .background(TuckTheme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .keyboardShortcut(.defaultAction)
    }

    /// First run: show how to move icons behind the divider.
    private var setup: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SET UP IN 20 SECONDS").font(DG.mono(10, .semibold)).foregroundStyle(TuckTheme.accent)
            step(1, "Find the thin line", "It's just to the left of Tuck's icon in your menu bar.")
            step(2, "Hold ⌘ and drag icons left of it", "Everything on the left side gets tucked. Keep Wi-Fi, battery and anything you watch on the right.")
            step(3, "Press Done", "Then click the line, or press ⌃⌘T, whenever you need them.")
            Button { withAnimation(DG.Motion.open) { tuck.onboarded = true; tuck.tuck() } } label: {
                HStack { Text("Done, tuck them").font(DG.sans(14, .semibold)); Spacer(); Keycap("↩") }
            }
            .buttonStyle(TuckButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(!tuck.dividerReady)
        }
        .padding(14)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TuckTheme.accent.opacity(0.35), lineWidth: 1))
    }

    private func step(_ n: Int, _ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(DG.mono(12, .semibold)).foregroundStyle(TuckTheme.ink)
                .frame(width: 22, height: 22).background(TuckTheme.accent, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DG.sans(13, .semibold))
                Text(body).font(DG.sans(12)).foregroundStyle(DG.sub).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct TuckChip: View {
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(TuckTheme.accent).frame(width: 6, height: 6)
            Text(text).font(DG.sans(11, .medium))
        }
        .foregroundStyle(TuckTheme.accent)
        .padding(.horizontal, 8).frame(height: 20)
        .background(TuckTheme.accent.opacity(0.14), in: Capsule())
    }
}

struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.98 : 1).animation(DG.Motion.tick, value: configuration.isPressed)
    }
}

struct TuckButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14).frame(height: 40).frame(maxWidth: .infinity)
            .foregroundStyle(TuckTheme.ink)
            .background(TuckTheme.accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .opacity(enabled ? 1 : 0.5)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(DG.Motion.tick, value: configuration.isPressed)
    }
}

struct TuckPill: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DG.mono(12, selected ? .semibold : .regular))
            .frame(maxWidth: .infinity).frame(height: 28)
            .foregroundStyle(selected ? TuckTheme.ink : DG.ink)
            .background(selected ? TuckTheme.accent : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(selected ? .clear : DG.stroke, lineWidth: 1))
            .animation(DG.Motion.select, value: selected)
    }
}

struct TuckToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? TuckTheme.accent : Color.white.opacity(0.16)).frame(width: 34, height: 20)
                Circle().fill(configuration.isOn ? TuckTheme.ink : .white).frame(width: 16, height: 16).padding(2)
            }
            .animation(DG.Motion.select, value: configuration.isOn)
            .onTapGesture { configuration.isOn.toggle() }
        }
    }
}
