// SPDX-License-Identifier: GPL-3.0-only
// Adapted from MissionControlDriver.swift, Copyright (C) 2026 LayoutKeeper contributors.
import AppKit

@MainActor
enum MissionControl {
    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func find(_ id: String, in root: AXUIElement, depth: Int = 0) -> [AXUIElement] {
        if attribute(root, kAXIdentifierAttribute) as? String == id { return [root] }
        guard depth < 12 else { return [] }
        let children = attribute(root, kAXChildrenAttribute) as? [AXUIElement] ?? []
        return children.flatMap { find(id, in: $0, depth: depth + 1) }
    }

    private static func groups() -> [AXUIElement] {
        for bundle in ["com.apple.WindowManager", "com.apple.dock"] {
            guard let host = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { continue }
            let root = AXUIElementCreateApplication(host.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.3)
            let groups = find("mc.display", in: root)
            if !groups.isEmpty { return groups }
        }
        return []
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute),
              let size = attribute(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &p),
              AXValueGetValue(size as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }

    static func addMissing(upTo count: Int, topology: () throws -> Topology) async throws {
        let initial = try topology()
        guard initial.desks.count < count else { return }
        let alreadyOpen = !groups().isEmpty
        if !alreadyOpen {
            let url = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
        defer {
            if !alreadyOpen && !groups().isEmpty {
                for down in [true, false] {
                    CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap)
                }
            }
        }
        try await DesktopStrip.fill(initial: initial.desks, count: count) { desks in
            var button: AXUIElement?
            for _ in 0..<20 {
                let now = try topology()
                guard now.desks == desks else { throw KeeperError("桌面顺序发生变化，请重新恢复") }
                let area = now.target.frame
                let center = CGPoint(x: area.midX, y: area.midY)
                let hits = groups().filter { frame(of: $0)?.contains(center) == true }
                if hits.count == 1 {
                    let buttons = find("mc.spaces.add", in: hits[0])
                    if buttons.count == 1 { button = buttons[0]; break }
                }
                try await Task.sleep(nanoseconds: 180_000_000)
            }
            guard let button, AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
                throw KeeperError("无法点击外接屏的「+」。请在调度中心补齐桌面后点「立即恢复」")
            }
        } observe: {
            try await Task.sleep(nanoseconds: 150_000_000)
            return try topology().desks
        }
    }
}
