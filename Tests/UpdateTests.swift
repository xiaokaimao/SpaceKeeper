import Foundation

private final class GitHubStub: URLProtocol {
    static var status = 200
    static var body = Data()
    static var requests = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        precondition(request.url?.absoluteString == "https://api.github.com/repos/xiaokaimao/SpaceKeeper/releases/latest")
        Self.requests += 1
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main @MainActor
struct UpdateTests {
    static func main() async throws {
        precondition(ReleaseVersion("1.2") == ReleaseVersion("v1.2.0"))
        precondition(ReleaseVersion("v1.10")! > ReleaseVersion("1.9.9")!)
        for label in ["v", "1.2-rc1", "1..3", "2/next", "-1", "1.2.3.4"] {
            precondition(ReleaseVersion(label) == nil)
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bundle")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(contentsOf: URL(fileURLWithPath: "Info.plist")).write(to: dir.appendingPathComponent("Info.plist"))
        let bundle = Bundle(url: dir)!
        let suite = "test.SpaceKeeper." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GitHubStub.self]
        let session = URLSession(configuration: config)
        let checker = ReleaseUpdates(bundle: bundle, defaults: defaults, session: session)
        func complete() async throws {
            for _ in 0..<100 where checker.checking { try await Task.sleep(nanoseconds: 10_000_000) }
            precondition(!checker.checking)
        }
        checker.setAutomatic(false)
        checker.checkIfDue()
        precondition(GitHubStub.requests == 0 && !checker.checking)
        func release(_ tag: String, prerelease: Bool = false) -> Data {
            Data("{\"tag_name\":\"\(tag)\",\"draft\":false,\"prerelease\":\(prerelease)}".utf8)
        }
        GitHubStub.body = release("v99.10")
        checker.setAutomatic(true)
        checker.check()
        try await complete()
        precondition(GitHubStub.requests == 1 && checker.newTag == "v99.10")
        precondition(checker.releaseURL?.absoluteString == "https://github.com/xiaokaimao/SpaceKeeper/releases/tag/v99.10")
        let reopened = ReleaseUpdates(bundle: bundle, defaults: defaults, session: session)
        reopened.checkIfDue()
        precondition(reopened.newTag == checker.newTag && !reopened.checking)
        GitHubStub.status = 429
        checker.check()
        try await complete()
        precondition(checker.message.contains("失败") && checker.newTag != nil)
        GitHubStub.status = 200
        for data in [release(checker.version), release("v99.10", prerelease: true)] {
            GitHubStub.body = data
            checker.check()
            try await complete()
            precondition(checker.newTag == nil && checker.releaseURL == nil)
        }
        GitHubStub.status = 404
        checker.check()
        try await complete()
        precondition(checker.message.contains("尚无"))
        print("PASS: version comparisons, newer/current/missing releases, throttling, opt-out, repeated requests and cached results")
    }
}
