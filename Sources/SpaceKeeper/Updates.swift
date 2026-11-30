import Foundation
import Combine

struct ReleaseVersion: Comparable {
    private let parts: [Int]
    init?(_ label: String) {
        let value = label.hasPrefix("v") ? label.dropFirst() : label[...]
        let fields = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(fields.count) else { return nil }
        var numbers: [Int] = []
        for field in fields {
            guard !field.isEmpty, field.utf8.allSatisfy({ (48...57).contains($0) }),
                  let n = Int(field) else { return nil }
            numbers.append(n)
        }
        parts = numbers + Array(repeating: 0, count: 3 - numbers.count)
    }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
}

@MainActor
final class ReleaseUpdates: ObservableObject {
    static let project = URL(string: "https://github.com/xiaokaimao/SpaceKeeper")!
    private static let latest = URL(string: "https://api.github.com/repos/xiaokaimao/SpaceKeeper/releases/latest")!
    let version: String
    let build: String
    @Published private(set) var checking = false
    @Published private(set) var message = "尚未检查更新"
    @Published private(set) var newTag: String?
    @Published private(set) var automatic: Bool
    private let defaults: UserDefaults
    private let session: URLSession
    private var lastAttempt: Date?
    private struct Record: Codable {
        let date: Date
        let tag: String?
    }
    private var record: Record?
    var releaseURL: URL? {
        newTag.map { Self.project.appendingPathComponent("releases/tag").appendingPathComponent($0) }
    }

    init(bundle: Bundle = .main, defaults: UserDefaults = .standard, session: URLSession = .shared) {
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        self.defaults = defaults
        self.session = session
        automatic = defaults.object(forKey: "checkReleasesAutomatically") as? Bool ?? true
        if let data = defaults.data(forKey: "latestReleaseRecord"),
           let saved = try? JSONDecoder().decode(Record.self, from: data) {
            try? apply(saved.tag)
            record = saved
        }
    }

    func setAutomatic(_ enabled: Bool) {
        automatic = enabled
        defaults.set(enabled, forKey: "checkReleasesAutomatically")
        if enabled { checkIfDue() }
    }

    func checkIfDue(now: Date = Date()) {
        guard automatic else { return }
        if let date = record?.date, (0..<86400).contains(now.timeIntervalSince(date)) { return }
        if let date = lastAttempt, (0..<3600).contains(now.timeIntervalSince(date)) { return }
        check()
    }

    func check() {
        guard !checking else { return }
        checking = true
        lastAttempt = Date()
        Task {
            defer { checking = false }
            do {
                var request = URLRequest(url: Self.latest, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("SpaceKeeper/\(version)", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw KeeperError("未收到 GitHub 响应") }
                let tag = try Self.tag(from: data, status: http.statusCode)
                try apply(tag)
                let saved = Record(date: Date(), tag: tag)
                defaults.set(try JSONEncoder().encode(saved), forKey: "latestReleaseRecord")
                record = saved
            } catch { message = "检查失败：\(error.localizedDescription)" }
        }
    }

    static func tag(from data: Data, status: Int) throws -> String? {
        switch status {
        case 404: return nil
        case 403, 429: throw KeeperError("GitHub 拒绝了请求，请稍后重试")
        case 200: break
        default: throw KeeperError("GitHub 返回 HTTP \(status)")
        }
        struct Release: Decodable { let tag_name: String; let draft: Bool; let prerelease: Bool }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard !release.draft, !release.prerelease else { return nil }
        guard ReleaseVersion(release.tag_name) != nil else { throw KeeperError("Release 标签需要使用数字版本号，例如 v1.3.0") }
        return release.tag_name
    }

    private func apply(_ tag: String?) throws {
        guard let tag else {
            newTag = nil
            message = "GitHub 上尚无可用的正式 Release"
            return
        }
        guard let latest = ReleaseVersion(tag), let local = ReleaseVersion(version) else {
            throw KeeperError("无法识别版本号")
        }
        newTag = latest > local ? tag : nil
        message = latest > local ? "发现新版本 \(tag)" : "你使用的已是最新版本"
    }
}
