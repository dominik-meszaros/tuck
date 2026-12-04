import AppKit
import ApplicationServices
import TuckNative

/// macOS 27 draws the whole menu bar as one window, so the old trick (a very wide divider that pushes
/// icons off screen) no longer hides anything. On 27 Tuck reads where each app's icons sit through
/// Accessibility, then asks macOS to show only the apps right of the divider.
/// Approach adapted from Hidden Bar (MIT License, Copyright (c) 2019 Dwarves Foundation).
enum MenuBar27 {
    /// macOS 27 or later, with the private framework present.
    static var isNeeded: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 }
    static var isAvailable: Bool { isNeeded && TuckNativeIsAvailable() }

    static var hasAccessibility: Bool { AXIsProcessTrusted() }
    static func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// System item ids macOS keeps by number (clock, Wi-Fi, battery, sound, Control Center...).
    /// Unknown ids are ignored, so the range covers items a given Mac doesn't have.
    static let systemItems = Array(0..<64)
    /// Bundles whose items are macOS's own; always kept.
    static let systemOwners: Set<String> = ["com.apple.MenuBarAgent", "com.apple.controlcenter"]

    struct Item { let bundle: String?; let frame: CGRect; let unreadable: Bool }

    /// Bundle ids to keep visible: every app with an icon right of the divider (or one we couldn't read).
    /// Runs Accessibility reads off the main thread; completion on main.
    static func visibleBundles(dividerFrame: CGRect, own: String?, completion: @escaping ([String]) -> Void) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.processIdentifier != ownPID && !["xpc", "appex"].contains($0.bundleURL?.pathExtension ?? "")
        }.map { (pid: $0.processIdentifier, bundle: $0.bundleIdentifier) }
        let screens = NSScreen.screens.map(\.frame)
        DispatchQueue.global(qos: .userInitiated).async {
            var items: [[Item]] = Array(repeating: [], count: apps.count)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: apps.count) { i in
                let r = read(pid: apps[i].pid, bundle: apps[i].bundle)
                lock.lock(); items[i] = r; lock.unlock()
            }
            var keep = Set(systemOwners)
            if let own { keep.insert(own) }
            let dividerScreen = screens.first { $0.minX <= dividerFrame.midX && dividerFrame.midX < $0.maxX }
            for item in items.joined() {
                guard let bundle = item.bundle else { continue }
                if item.unreadable { keep.insert(bundle); continue }
                // Status items line up from each display's right edge, so compare distances from that edge.
                let itemScreen = screens.first { $0.minX <= item.frame.midX && item.frame.midX < $0.maxX }
                guard let ds = dividerScreen, let ise = itemScreen else { keep.insert(bundle); continue }
                let itemFromRight = ise.maxX - item.frame.midX
                let dividerFromRight = ds.maxX - dividerFrame.midX
                if itemFromRight < dividerFromRight { keep.insert(bundle) }
            }
            let result = keep.sorted()
            DispatchQueue.main.async { completion(result) }
        }
    }

    private static func read(pid: pid_t, bundle: String?) -> [Item] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var bar: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &bar)
        if err == .cannotComplete { return bundle == nil ? [] : [Item(bundle: bundle, frame: .zero, unreadable: true)] }
        guard err == .success, let bar else { return [] }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
              let list = children as? [AXUIElement] else { return [] }
        return list.map { child in
            if let f = frame(of: child) { return Item(bundle: bundle, frame: f, unreadable: false) }
            return Item(bundle: bundle, frame: .zero, unreadable: true)
        }
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        var pos: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &pos) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let pos, let size else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pos as! AXValue, .cgPoint, &p)
        AXValueGetValue(size as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }

    /// Holds the hide until invalidated (or Tuck quits, when macOS restores the bar by itself).
    final class Hold {
        private var raw: Any?
        init(_ raw: Any) { self.raw = raw }
        func invalidate() { if let r = raw { raw = nil; TuckNativeInvalidate(r) } }
        deinit { invalidate() }
    }

    static func hide(keeping bundles: [String], completion: @escaping (Hold?, String?) -> Void) {
        TuckNativeActivate(systemItems.map { NSNumber(value: $0) }, bundles) { assertion, error in
            if let assertion { completion(Hold(assertion), nil) }
            else { completion(nil, error?.localizedDescription ?? "macOS didn't accept the request") }
        }
    }
}
