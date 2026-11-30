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

struct SavedWindow: Codable, Equatable {
    let key: WindowKey
    let slot: Int
}

struct Layout: Codable, Equatable {
    let version: Int
    let count: Int
    let windows: [SavedWindow]

    func validate() throws {
        guard version == 1, count > 0, count <= 16,
              Set(windows.map(\.key)).count == windows.count,
              windows.allSatisfy({ (0..<count).contains($0.slot) }) else {
            throw KeeperError("记录格式异常，已暂停自动记录")
        }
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
