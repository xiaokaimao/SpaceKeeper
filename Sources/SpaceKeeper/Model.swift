import AppKit

struct KeeperError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum SpaceKind { case ordinary, fullScreenOrSplit, unknown }
struct Space {
    let id: UInt64
    let displayToken: String
    let kind: SpaceKind
    let active: Bool
    let uuid: String?
}

struct Screen {
    let token: String
    let name: String
    let id: CGDirectDisplayID
    var external: Bool { CGDisplayIsBuiltin(id) == 0 }
    var frame: CGRect { CGDisplayBounds(id) }

    static var connected: [Screen] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
            else { return nil }
            return Screen(token: CFUUIDCreateString(nil, uuid) as String, name: screen.localizedName, id: number.uint32Value)
        }
    }
}

struct WindowKey: Codable, Hashable {
    let id: UInt32
    let pid: Int32
    let bundle: String
    let launched: UInt64

    static func start(of app: NSRunningApplication) -> UInt64? {
        let start = SKProcessStart(app.processIdentifier)
        return start == 0 ? nil : start
    }
}

struct LocatedWindow {
    let key: WindowKey
    let space: UInt64
}

struct SavedWindow: Codable, Equatable {
    let key: WindowKey
    let slot: Int
}

struct DisplayGroup: Codable, Equatable {
    let token: String
    let name: String
    let count: Int
}

enum DisplayRoute: Equatable {
    case active([String])
    case disconnected, waitingForPartner, unsupported

    init(connected: [String], pair: [DisplayGroup]?) {
        let known = pair?.map(\.token) ?? []
        switch connected.count {
        case 0: self = .disconnected
        case 1: self = known.contains(connected[0]) ? .waitingForPartner : .active(connected)
        case 2 where Set(connected).count == 2:
            if known.isEmpty { self = .active(connected) }
            else if Set(known) == Set(connected) { self = .active(known) }
            else { self = .unsupported }
        default: self = .unsupported
        }
    }
}

struct Layout: Codable, Equatable {
    let version: Int
    let count: Int
    let windows: [SavedWindow]

    var pair: [DisplayGroup]? = nil

    func validate() throws {
        if let pair {
            guard version == 2, pair.count == 2, Set(pair.map(\.token)).count == 2,
                  pair.allSatisfy({ !$0.token.isEmpty && (1...16).contains($0.count) }),
                  pair[0].count + pair[1].count == count else { throw KeeperError("双屏桌面分组无效") }
        } else if version != 1 || !(1...16).contains(count) {
            throw KeeperError("无法识别已保存的单屏布局")
        }
        guard
              Set(windows.map(\.key)).count == windows.count,
              windows.allSatisfy({ (0..<count).contains($0.slot) }) else {
            throw KeeperError("记录格式异常，已暂停自动记录")
        }
    }

    func counts(on tokens: [String]) throws -> [Int] {
        guard DisplayRoute(connected: tokens, pair: pair) == .active(tokens) else {
            throw KeeperError("当前外接屏与保存的分组不匹配")
        }
        if tokens.count == 1 {
            guard count <= 16 else { throw KeeperError("合并需要超过 16 个桌面，已保留双屏记录") }
            return [count]
        }
        guard let pair else { throw KeeperError("请先记录这两块屏幕的布局") }
        return pair.map(\.count)
    }

    // Only the managed prefix of each display contributes slots. Surplus native desktops
    // on A must never shift B's first window into a different logical slot.
    static func slots(desks: [[UInt64]], counts: [Int]) throws -> [UInt64] {
        guard desks.count == counts.count else { throw KeeperError("外接屏数量已变化") }
        var result: [UInt64] = []
        for (available, needed) in zip(desks, counts) {
            guard needed > 0, available.count >= needed else {
                throw KeeperError("桌面数少于已记录的分组，请恢复布局或在双屏上重新记录")
            }
            result.append(contentsOf: available.prefix(needed))
        }
        return result
    }

    static func capture(views: [Topology], windows: [LocatedWindow], previous: Layout?, redefine: Bool) throws -> Layout {
        let tokens = views.map { $0.target.token }
        guard DisplayRoute(connected: tokens, pair: previous?.pair) == .active(tokens) else {
            throw KeeperError("当前显示器组合不完整，已保留布局")
        }
        var pair = previous?.pair
        if tokens.count == 2 && (pair == nil || redefine) {
            pair = views.map { DisplayGroup(token: $0.target.token, name: $0.target.name, count: $0.desks.count) }
        }
        let counts: [Int]
        if let pair {
            counts = tokens.count == 1 ? [pair.reduce(0) { $0 + $1.count }] : pair.map(\.count)
        } else {
            counts = views.map { $0.desks.count }
        }
        let slots = try slots(desks: views.map(\.desks), counts: counts)
        let recorded = windows.compactMap { window in
            slots.firstIndex(of: window.space).map { SavedWindow(key: window.key, slot: $0) }
        }.sorted { $0.key.id < $1.key.id }
        let layout = Layout(version: pair == nil ? 1 : 2, count: slots.count, windows: recorded, pair: pair)
        try layout.validate()
        return layout
    }

    static let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("SpaceKeeper/shared-layout.json")

    static func load(from url: URL = url) throws -> Layout? {
        do {
            let layout = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
            try layout.validate()
            return layout
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func save(to url: URL = url) throws {
        try validate()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

struct Topology {
    let target: Screen
    let spaces: [Space]
    var desks: [UInt64] {
        spaces.filter { $0.displayToken == target.token && $0.kind == .ordinary }.map(\.id)
    }
}

// A reconnect can race with macOS restoring Spaces on its own. Read back each addition before
// pressing again, and preserve the left-to-right order of all existing desktops.
@MainActor
enum DesktopStrip {
    static func fill(initial: [UInt64], count: Int,
                     press: ([UInt64]) async throws -> Void,
                     observe: () async throws -> [UInt64]) async throws {
        var desks = initial
        while desks.count < count {
            try await press(desks)
            let before = desks
            for _ in 0..<20 {
                let after = try await observe()
                if after == before { continue }
                guard after.count == before.count + 1, Set(after).count == after.count,
                      after.filter({ before.contains($0) }) == before else {
                    throw KeeperError("新增桌面后顺序异常，请检查调度中心")
                }
                desks = after
                break
            }
            guard desks != before else { throw KeeperError("系统未确认新增桌面，请检查调度中心") }
        }
    }
}
