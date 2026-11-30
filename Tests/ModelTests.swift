import Foundation

struct CheckFailed: Error {}
func check(_ value: Bool) throws { if !value { throw CheckFailed() } }

@main
struct ModelTests {
    @MainActor
    static func main() async throws {
        // The source and destination monitors have unrelated runtime Space IDs.
        var screens: [UInt64] = [250]
        var presses = 0
        try await DesktopStrip.fill(initial: screens, count: 3) { before in
            try check(before == screens)
            presses += 1
            screens.append(screens.last! + 11)
        } observe: { screens }
        try check(presses == 2 && screens == [250, 261, 272])
        try await DesktopStrip.fill(initial: screens, count: 2) { _ in throw CheckFailed() } observe: { throw CheckFailed() }

        var samples: [[UInt64]] = [[9], [9], [9, 10]]
        try await DesktopStrip.fill(initial: [9], count: 2) { _ in } observe: {
            guard !samples.isEmpty else { throw CheckFailed() }
            return samples.removeFirst()
        }
        try check(samples.isEmpty)

        for unexpected: [UInt64] in [[1, 2], [2, 1, 3], [1, 2, 2], [1, 2, 3, 4]] {
            var clicks = 0
            do {
                try await DesktopStrip.fill(initial: [1, 2], count: 3) { _ in clicks += 1 } observe: { unexpected }
                throw CheckFailed()
            } catch is KeeperError { try check(clicks == 1) }
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = directory.appendingPathComponent("shared-layout.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = WindowKey(id: 10, pid: 500, bundle: "test", launched: 42)
        let layout = Layout(version: 1, count: 3, windows: [.init(key: key, slot: 2)])
        try check(try Layout.load(from: file) == nil)
        try layout.save(to: file)
        try check(try Layout.load(from: file) == layout)
        for invalid in [Layout(version: 2, count: 3, windows: []),
                        Layout(version: 1, count: 2, windows: layout.windows),
                        Layout(version: 1, count: 3, windows: layout.windows + layout.windows)] {
            do { try invalid.save(to: file); throw CheckFailed() } catch is KeeperError {}
            try check(try Layout.load(from: file) == layout)
        }
        print("PASS: missing/excess desktops, delayed or unexpected readback, layout persistence and invalid snapshots")
    }
}
