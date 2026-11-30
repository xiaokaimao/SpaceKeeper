import AppKit

@MainActor
final class Engine {
    let system = SystemSpaces()
    private let excludedPID: Int32?
    init(excludingPID: Int32? = nil) { excludedPID = excludingPID }

    func topology(expected: [String]) throws -> [Topology] {
        guard AXIsProcessTrusted() else { throw KeeperError("需要辅助功能权限") }
        guard NSScreen.screensHaveSeparateSpaces else { throw KeeperError("请开启「显示器具有单独的空间」并重新登录") }
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any],
           session["CGSSessionScreenIsLocked"] as? Bool == true {
            throw KeeperError("屏幕已锁定")
        }
        let screens = Screen.connected
        let external = screens.filter(\.external)
        guard (1...2).contains(expected.count), Set(external.map(\.token)) == Set(expected),
              external.count == expected.count,
              external.allSatisfy({ CGDisplayIsAsleep($0.id) == 0 && CGDisplayIsInMirrorSet($0.id) == 0 })
        else { throw KeeperError("外接屏已变化、休眠或处于镜像模式") }
        let spaces = try system.spaces(displays: screens)
        guard Set(spaces.map(\.displayToken)) == Set(screens.map(\.token)),
              Set(spaces.map(\.id)).count == spaces.count else { throw KeeperError("系统尚未就绪，无法区分各显示器的桌面") }
        return try expected.map { token in
            guard let screen = external.first(where: { $0.token == token }) else { throw KeeperError("找不到外接屏") }
            let view = Topology(target: screen, spaces: spaces)
            guard !view.desks.isEmpty else { throw KeeperError("外接屏普通桌面尚未就绪") }
            return view
        }
    }

    // Reading all layers with optionAll also covers windows on inactive Spaces.
    private func inventory(only id: UInt32? = nil) throws -> [LocatedWindow] {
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
            return LocatedWindow(key: key, space: spaces[0])
        }
    }

    func capture(on tokens: [String], previous: Layout? = nil, redefine: Bool = false) throws -> Layout {
        let views = try topology(expected: tokens)
        let layout = try Layout.capture(views: views, windows: inventory(), previous: previous, redefine: redefine)
        guard try topology(expected: tokens).map(\.desks) == views.map(\.desks) else {
            throw KeeperError("桌面刚刚变化，请稍后重试")
        }
        return layout
    }

    struct Result {
        var placed = 0
        var gone = 0
        var failed = 0
    }

    func restore(_ layout: Layout, on tokens: [String]) async throws -> Result {
        try layout.validate()
        guard SPControlledBridgeAvailable() != 0 else { throw KeeperError("此系统缺少兼容的跨桌面移动接口") }
        let counts = try layout.counts(on: tokens)
        func current() throws -> [Topology] {
            try Task.checkCancellation()
            return try topology(expected: tokens)
        }
        var prepared: [[UInt64]] = []
        for (index, count) in counts.enumerated() {
            try await MissionControl.addMissing(upTo: count) {
                let views = try current()
                guard Array(views.prefix(index).map(\.desks)) == prepared else { throw KeeperError("已准备的桌面发生变化") }
                return views[index]
            }
            prepared.append(try current()[index].desks)
        }
        func checkedSpaces() throws -> [Space] {
            let views = try current()
            guard views.map(\.desks) == prepared else { throw KeeperError("外接屏桌面顺序已改变，原记录已保留") }
            return views[0].spaces
        }
        _ = try checkedSpaces()
        let destinations = try Layout.slots(desks: prepared, counts: counts)
        var result = Result()
        for entry in layout.windows {
            let spaces = try checkedSpaces()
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
            guard spaces.contains(where: { $0.id == window.space && $0.kind == .ordinary }),
                  SKMove(id, target) != 0 else { result.failed += 1; continue }
            var verified = false
            for _ in 0..<12 {
                try await Task.sleep(nanoseconds: 120_000_000)
                _ = try checkedSpaces()
                if try system.membership(windowID: id) == [target] { verified = true; break }
            }
            if verified { result.placed += 1 } else { result.failed += 1 }
        }
        return result
    }
}
