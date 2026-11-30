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
        try dualMonitorRoundTrip(key: key, file: file)
        print("PASS: dual/single round trip, reversed plugs, partial connections, surplus desktops, home edits and persisted grouping")
        print("PASS: missing/excess desktops, delayed or unexpected readback, layout persistence and invalid snapshots")
    }

    static func dualMonitorRoundTrip(key: WindowKey, file: URL) throws {
        func view(_ name: String, _ ids: [UInt64]) -> Topology {
            let target = Screen(token: name, name: name, id: 0)
            let spaces = ids.map { Space(id: $0, displayToken: name, kind: .ordinary, active: false, uuid: nil) }
            return Topology(target: target, spaces: spaces)
        }
        let a = view("A", [11, 12, 13])
        let b = view("B", [21, 22])
        let c = view("C", [30, 31, 32, 33, 34, 35])
        let second = WindowKey(id: 11, pid: 501, bundle: "app2", launched: 50)
        let legacy = try Layout.load(from: file)!
        let lab = try Layout.capture(views: [a, b], windows: [.init(key: key, space: 13), .init(key: second, space: 21)],
                                     previous: legacy, redefine: false)
        try check(lab.windows.map(\.slot) == [2, 3] && lab.count == 5)
        try lab.save(to: file)
        let pair = try Layout.load(from: file)!.pair
        try check(pair?.map(\.count) == [3, 2])
        for transient in [["A"], ["B"]] {
            try check(DisplayRoute(connected: transient, pair: pair) == .waitingForPartner)
        }
        do {
            _ = try Layout.capture(views: [a], windows: [], previous: lab, redefine: true)
            throw CheckFailed()
        } catch is KeeperError {}
        try check(DisplayRoute(connected: [], pair: pair) == .disconnected)
        try check(DisplayRoute(connected: ["A", "C"], pair: pair) == .unsupported)
        try check(DisplayRoute(connected: ["C"], pair: pair) == .active(["C"]))
        let merged = try Layout.slots(desks: [c.desks], counts: lab.counts(on: ["C"]))
        try check(lab.windows.map { merged[$0.slot] } == [32, 33])
        // At home, move the first window from A3 to C5, keep the second at C4.
        let home = try Layout.capture(views: [c], windows: [.init(key: key, space: 34), .init(key: second, space: 33)],
                                      previous: lab, redefine: false)
        try check(home.pair == pair && home.count == 5)
        try check(DisplayRoute(connected: ["B", "A"], pair: home.pair) == .active(["A", "B"]))
        let rebuilt = try Layout.slots(desks: [[101, 102, 103, 104], [201, 202]], counts: home.counts(on: ["A", "B"]))
        try check(home.windows.map { rebuilt[$0.slot] } == [202, 201])
        do {
            _ = try Layout.slots(desks: [[101, 102], [201, 202]], counts: [3, 2])
            throw CheckFailed()
        } catch is KeeperError {}
        let revised = try Layout.capture(views: [view("A", [11, 12]), b], windows: [], previous: home, redefine: true)
        try check(revised.pair?.map(\.count) == [2, 2])
    }

}
