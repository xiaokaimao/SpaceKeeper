import AppKit

// Integration test. The only window passed to restore belongs to this process.
// Uses existing Spaces and does not create desktops, activate another app, or write a shared layout.
@main
struct Fixture {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Task { @MainActor in
            do {
                try await run()
                print("PASS: temporary window restored to the selected external desktop")
                exit(0)
            } catch {
                fputs("Fixture: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
        app.run()
    }

    @MainActor
    static func run() async throws {
        let engine = Engine()
        let tokens = Screen.connected.filter(\.external).map(\.token)
        guard tokens.count == 1 else { throw KeeperError("窗口测试需要一台外接屏") }
        let topology = try engine.topology(expected: tokens)[0]
        guard topology.desks.count >= 2,
              let builtIn = NSScreen.screens.first(where: { screen in
                  guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
                  return CGDisplayIsBuiltin(n.uint32Value) != 0
              }) else { throw KeeperError("测试需要内置屏和至少两个已有外接桌面") }
        let window = NSWindow(contentRect: NSRect(x: builtIn.visibleFrame.midX - 140, y: builtIn.visibleFrame.midY,
                                                  width: 280, height: 120),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "SpaceKeeper 临时验证窗口"
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(nanoseconds: 600_000_000)
        let own = NSRunningApplication.current
        let id = UInt32(window.windowNumber)
        guard let bundle = own.bundleIdentifier, let launch = WindowKey.start(of: own),
              let source = try engine.system.membership(windowID: id).first,
              topology.spaces.contains(where: { $0.id == source && $0.displayToken != topology.target.token }),
              let slot = topology.desks.firstIndex(where: { dest in
                  topology.spaces.contains { $0.id == dest && !$0.active }
              }) else { throw KeeperError("无法确认临时窗口或目标桌面") }
        let key = WindowKey(id: id, pid: own.processIdentifier, bundle: bundle, launched: launch)
        let sample = Layout(version: 1, count: topology.desks.count, windows: [.init(key: key, slot: slot)])
        let result = try await engine.restore(sample, on: tokens)
        guard result.placed == 1, result.failed == 0,
              try engine.system.membership(windowID: id) == [topology.desks[slot]] else {
            throw KeeperError("移动未通过回读：已归位 \(result.placed)，待重试 \(result.failed)，已关闭 \(result.gone)")
        }
        let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
        guard let bounds = rows?.first?[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds),
              topology.target.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) else {
            throw KeeperError("窗口归属已恢复，但窗口中心未落在外接屏上")
        }
        let captured = try engine.capture(on: tokens)
        guard captured.windows.contains(sample.windows[0]) else { throw KeeperError("后台桌面上的临时窗口未被记录") }
        let again = try await engine.restore(sample, on: tokens)
        guard again.placed == 1 else { throw KeeperError("重复恢复失败") }
    }
}
