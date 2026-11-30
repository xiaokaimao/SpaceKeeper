import AppKit

@MainActor
final class Engine {
    let system = SystemSpaces()
    private let excludedPID: Int32?
    init(excludingPID: Int32? = nil) { excludedPID = excludingPID }

    func topology(expected: String? = nil) throws -> Topology {
        guard AXIsProcessTrusted() else { throw KeeperError("需要辅助功能权限") }
        guard NSScreen.screensHaveSeparateSpaces else { throw KeeperError("请开启「显示器具有单独的空间」并重新登录") }
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any],
           session["CGSSessionScreenIsLocked"] as? Bool == true {
            throw KeeperError("屏幕已锁定")
        }
        let screens = Screen.connected
        let external = screens.filter(\.external)
        guard external.count == 1 else { throw KeeperError("需要恰好一台外接屏") }
        let target = external[0]
        guard CGDisplayIsAsleep(target.id) == 0, CGDisplayIsInMirrorSet(target.id) == 0,
              expected == nil || expected == target.token else { throw KeeperError("外接屏已变化、休眠或处于镜像模式") }
        let spaces = try system.spaces(displays: screens)
        guard Set(spaces.map(\.displayToken)) == Set(screens.map(\.token)),
              Set(spaces.map(\.id)).count == spaces.count else { throw KeeperError("系统尚未就绪，无法区分各显示器的桌面") }
        let view = Topology(target: target, spaces: spaces)
        guard !view.desks.isEmpty else { throw KeeperError("外接屏普通桌面尚未就绪") }
        return view
    }

    struct Window {
        let key: WindowKey
        let space: UInt64
    }

    // Reading all layers with optionAll also covers windows on inactive Spaces.
    private func inventory(only id: UInt32? = nil) throws -> [Window] {
        let options: CGWindowListOption = id == nil ? [.optionAll, .excludeDesktopElements] : [.optionIncludingWindow]
        guard let rows = CGWindowListCopyWindowInfo(options, id ?? kCGNullWindowID) as? [[String: Any]] else {
            throw KeeperError("无法读取系统窗口")
        }
        let apps = Dictionary(uniqueKeysWithValues: NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != excludedPID }.map { ($0.processIdentifier, $0) })
        let keys: [WindowKey] = rows.compactMap { row in
            guard row[kCGWindowLayer as String] as? Int == 0,
                  let number = row[kCGWindowNumber as String] as? UInt32,
                  let pid = row[kCGWindowOwnerPID as String] as? Int32, let app = apps[pid],
                  let bundle = app.bundleIdentifier, let launch = WindowKey.start(of: app) else { return nil }
            return WindowKey(id: number, pid: pid, bundle: bundle, launched: launch)
        }
        guard let traits = system.windowServerTraits(windowIDs: keys.map(\.id)) else {
            throw KeeperError("此版本的窗口类型接口不可用")
        }
        return try keys.compactMap { key in
            guard let t = traits[key.id] else { throw KeeperError("窗口列表正在变化，请稍后重试") }
            guard t.parentID == 0, t.looksLikeDocumentWindow, t.isOrderedIn, !t.minimizedHint else { return nil }
            let spaces = try system.membership(windowID: key.id)
            guard spaces.count == 1 else { return nil }
            return Window(key: key, space: spaces[0])
        }
    }

    func capture(on token: String) throws -> Layout {
        let before = try topology(expected: token).desks
        let saved = try inventory().compactMap { window in
            before.firstIndex(of: window.space).map { SavedWindow(key: window.key, slot: $0) }
        }.sorted { $0.key.id < $1.key.id }
        guard try topology(expected: token).desks == before else { throw KeeperError("桌面刚刚变化，请稍后重试") }
        return Layout(version: 1, count: before.count, windows: saved)
    }

    struct Result {
        var placed = 0
        var gone = 0
        var failed = 0
    }

    func restore(_ layout: Layout, on token: String) async throws -> Result {
        try layout.validate()
        guard SPControlledBridgeAvailable() != 0 else { throw KeeperError("此系统缺少兼容的跨桌面移动接口") }
        func current() throws -> Topology {
            try Task.checkCancellation()
            return try topology(expected: token)
        }
        try await MissionControl.addMissing(upTo: layout.count, topology: current)
        let destinations = try current().desks
        var result = Result()
        for entry in layout.windows {
            let view = try current()
            guard view.desks == destinations else { throw KeeperError("外接屏桌面顺序已改变，原记录已保留") }
            let id = entry.key.id
            let matches = try inventory(only: id)
            guard let window = matches.first(where: { $0.key == entry.key }) else {
                // A still-running owner may have minimized the window or moved it to all desktops.
                let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
                let sameOwner = NSRunningApplication(processIdentifier: entry.key.pid).flatMap(WindowKey.start(of:)) == entry.key.launched
                let stillListed = rows?.contains { $0[kCGWindowOwnerPID as String] as? Int32 == entry.key.pid }
                if sameOwner && stillListed != false {
                    result.failed += 1
                } else { result.gone += 1 }
                continue
            }
            let target = destinations[entry.slot]
            if window.space == target { result.placed += 1; continue }
            guard view.spaces.contains(where: { $0.id == window.space && $0.kind == .ordinary }),
                  SKMove(id, target) != 0 else { result.failed += 1; continue }
            var verified = false
            for _ in 0..<12 {
                try await Task.sleep(nanoseconds: 120_000_000)
                guard try current().desks == destinations else { throw KeeperError("桌面已变化，原记录已保留") }
                if try system.membership(windowID: id) == [target] { verified = true; break }
            }
            if verified { result.placed += 1 } else { result.failed += 1 }
        }
        return result
    }
}
