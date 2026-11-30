import AppKit

MainActor.assumeIsolated {
    if CommandLine.arguments.contains("--diagnose") {
        let engine = Engine()
        print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        print("跨桌面接口：\(SPControlledBridgeAvailable() != 0 ? "可用" : "不可用")")
        print("当前进程辅助功能权限：\(AXIsProcessTrusted() ? "已授权" : "未授权")")
        guard CGSessionCopyCurrentDictionary() != nil else {
            print("当前进程未连接图形会话")
            return
        }
        let screens = Screen.connected
        print("识别到 \(screens.filter(\.external).count) 台外接屏")
        if let spaces = try? engine.system.spaces(displays: screens) {
            for screen in screens {
                let count = spaces.filter { $0.kind == .ordinary && $0.displayToken == screen.token }.count
                print("\(screen.name)：\(count) 个普通桌面")
            }
        } else { print("当前进程无法读取桌面列表") }
    } else {
        let app = NSApplication.shared
        let delegate = KeeperApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
