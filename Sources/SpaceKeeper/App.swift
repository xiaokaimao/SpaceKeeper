import AppKit
import ServiceManagement
import SwiftUI
import Carbon

@MainActor
final class KeeperApp: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate, ObservableObject {
    private let engine = Engine(excludingPID: getpid())
    let updates = ReleaseUpdates()
    private var aboutWindow: NSWindow?
    private var mainWindow: NSWindow?
    private var item: NSStatusItem!
    private let menu = NSMenu()
    @Published private(set) var snapshot: Layout?
    private var targets: [String] = []
    @Published private var sleeping = false
    private var pending = true
    private var damaged = false
    private var suspended = false
    @Published private var operation: Task<Void, Never>?
    private var settle: Task<Void, Never>?
    private var epoch = 0
    private var retries = 0
    @Published private(set) var status = "正在检查显示器"
    private var smaller: Layout?
    @Published private(set) var auto = UserDefaults.standard.object(forKey: "automatic") as? Bool ?? true
    @Published private(set) var externalNames: [String] = []
    @Published private(set) var authorized = false
    @Published private(set) var permissionRequested = false
    @Published private(set) var relaunching = false
    @Published private(set) var permissionError: String?
    @Published private(set) var loginStatus = SMAppService.mainApp.status
    var ready: Bool { !targets.isEmpty && operation == nil && !sleeping && authorized }
    var canRestore: Bool { ready && hasLayoutForTargets }
    private var hasLayoutForTargets: Bool { snapshot != nil && (targets.count == 1 || snapshot?.pair != nil) }
    var restoring: Bool { operation != nil }

    func refreshAccessibility() {
        let access = AXIsProcessTrusted()
        guard authorized != access else { return }
        authorized = access
        permissionError = nil
        if !access {
            if operation != nil { pending = true }
            invalidate()
            status = "请授权辅助功能"
            return
        }
        permissionRequested = false
        if status == "请授权辅助功能" {
            if pending { suspended = false }
            displayChange()
            if !targets.isEmpty { status = "正在检查显示器" }
        }
    }

    func refreshPermissions() {
        refreshAccessibility()
        let login = SMAppService.mainApp.status
        if loginStatus != login { loginStatus = login }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        refreshPermissions()
        do { snapshot = try Layout.load() }
        catch { damaged = true; status = "无法读取已有记录，请手动记录以替换" }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: "SpaceKeeper")
        item.button?.toolTip = "SpaceKeeper · 外接屏桌面"
        let applicationMenu = NSMenu()
        let root = NSMenuItem()
        applicationMenu.addItem(root)
        root.submenu = NSMenu(title: "SpaceKeeper")
        root.submenu?.addItem(withTitle: "关于 SpaceKeeper", action: #selector(showAbout), keyEquivalent: "").target = self
        root.submenu?.addItem(withTitle: "检查更新…", action: #selector(checkUpdates), keyEquivalent: "").target = self
        root.submenu?.addItem(.separator())
        root.submenu?.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        root.submenu?.addItem(withTitle: "退出 SpaceKeeper", action: #selector(quit), keyEquivalent: "q").target = self
        NSApp.mainMenu = applicationMenu
        menu.delegate = self
        item.menu = menu
        NotificationCenter.default.addObserver(self, selector: #selector(displayChange),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(sleepNow), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(wakeNow), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(spaceChange), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        Timer.scheduledTimer(timeInterval: 20, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        updates.checkIfDue()
        displayChange()
        let event = NSAppleEventManager.shared().currentAppleEvent
        let loginLaunch = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
            || event?.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem)?.booleanValue == true
        if !authorized || !loginLaunch { showMainWindow() }
    }

    @objc func showMainWindow() {
        refreshPermissions()
        let window: NSWindow
        if let mainWindow {
            window = mainWindow
        } else {
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 555),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
            window.title = "SpaceKeeper"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: MainView(app: self))
            window.contentMinSize = NSSize(width: 590, height: 485)
            window.center()
            window.setFrameAutosaveName("SpaceKeeper.MainWindow")
            window.delegate = self
            mainWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showAbout() {
        if aboutWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: AboutView(updates: updates)))
            window.styleMask = [.titled, .closable]
            window.title = "关于 SpaceKeeper"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            aboutWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        aboutWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func checkUpdates() {
        showAbout()
        updates.check()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) { refreshPermissions() }

    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        if ![mainWindow, aboutWindow].compactMap({ $0 }).contains(where: { $0 !== closing && $0.isVisible }) {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }


    private func invalidate() {
        epoch += 1
        retries = 0
        operation?.cancel()
        operation = nil
        settle?.cancel()
        settle = nil
        smaller = nil
    }

    @objc private func sleepNow() {
        sleeping = true
        invalidate()
        targets = []
        pending = true
    }

    @objc private func wakeNow() { sleeping = false; displayChange() }

    @objc private func displayChange() {
        // First pairing follows the physical arrangement. Subsequent connections follow
        // the persisted UUID order, even if macOS enumerates B before A.
        let external = Screen.connected.filter(\.external).sorted {
            ($0.frame.minX, $0.frame.minY, $0.token) < ($1.frame.minX, $1.frame.minY, $1.token)
        }
        externalNames = external.map(\.name)
        let route = DisplayRoute(connected: external.map(\.token), pair: snapshot?.pair)
        let next: [String]
        switch route {
        case .active(let ordered): next = ordered
        case .disconnected: next = []; status = "等待外接屏接入"
        case .waitingForPartner: next = []; status = "等待另一块配对外接屏，已保留布局"
        case .unsupported: next = []; status = "当前显示器组合未参与此布局，已暂停"
        }
        if next != targets {
            invalidate()
            targets = next
            if !next.isEmpty { status = "正在检查显示器" }
            pending = true
            suspended = false
        }
        guard !next.isEmpty else { return }
        schedule(after: 3)
    }

    @objc private func spaceChange() { if settle == nil { schedule(after: 2) } }

    private func schedule(after seconds: UInt64) {
        settle?.cancel()
        settle = Task {
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
            settle = nil
            tick()
        }
    }

    @objc private func tick() {
        updates.checkIfDue()
        refreshPermissions()
        guard !sleeping, settle == nil, operation == nil, !targets.isEmpty else { return }
        guard authorized else { status = "请授权辅助功能"; return }
        guard !damaged else { status = "已有记录无法读取，请手动记录以替换"; return }
        guard !suspended else { return }
        if pending && hasLayoutForTargets {
            if auto { beginRestore(automatic: true) } else { status = "已保留上次布局，等待手动恢复" }
        } else {
            record(manual: false)
        }
    }

    private func record(manual: Bool) {
        do {
            let layout = try engine.capture(on: targets, previous: snapshot, redefine: manual)
            // Confirm losses twice before replacing a good snapshot during hotplug/WindowServer transitions.
            if !manual, let old = snapshot, old.pair == layout.pair,
               (layout.count < old.count || layout.windows.count < old.windows.count), smaller != layout {
                smaller = layout
                return
            }
            if layout != snapshot || manual { try layout.save() }
            snapshot = layout
            smaller = nil
            damaged = false
            suspended = false
            pending = false
            retries = 0
            status = "已记录 \(layout.count) 个桌面 · \(layout.windows.count) 个窗口"
        } catch { status = error.localizedDescription }
    }

    @objc func recordNow() {
        guard ready else { return }
        record(manual: true)
    }

    @objc func restoreNow() { beginRestore(automatic: false) }

    private func beginRestore(automatic: Bool) {
        guard canRestore, let snapshot else { return }
        let expected = targets
        let generation = epoch
        status = "正在恢复外接屏桌面…"
        operation = Task {
            defer {
                if generation == epoch {
                    operation = nil
                    if suspended && automatic && auto && retries < 2 {
                        retries += 1
                        suspended = false
                        schedule(after: UInt64(retries * 5))
                    }
                }
            }
            do {
                let result = try await engine.restore(snapshot, on: expected)
                guard generation == epoch else { return }
                suspended = result.failed > 0
                pending = suspended
                status = "已归位 \(result.placed) 个窗口"
                if result.gone > 0 { status += " · 已关闭 \(result.gone)" }
                if suspended { status += " · 待重试 \(result.failed)，原记录已保留" }
            } catch {
                guard generation == epoch else { return }
                pending = true
                suspended = true
                status = error.localizedDescription
            }
        }
    }

    @objc func toggleAuto() {
        auto.toggle()
        UserDefaults.standard.set(auto, forKey: "automatic")
        if auto { suspended = false; tick() }
    }

    @objc func authorize() {
        refreshAccessibility()
        guard !authorized else { return }
        permissionError = nil
        if permissionRequested {
            let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
            if !NSWorkspace.shared.open(pane) {
                permissionError = "请打开「系统设置 → 隐私与安全性」，找到 SpaceKeeper 的辅助功能权限。"
            }
        } else {
            permissionRequested = true
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }
    }

    func restartAndCheckPermission() {
        refreshAccessibility()
        guard !authorized, !relaunching else { return }
        relaunching = true
        permissionError = nil
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        let bundleURL = Bundle.main.bundleURL
        Task {
            do {
                let replacement = try await NSWorkspace.shared.openApplication(at: bundleURL, configuration: config)
                guard replacement.processIdentifier != getpid() else {
                    throw KeeperError("系统仍在使用当前进程")
                }
                NSApp.terminate(nil)
            } catch {
                relaunching = false
                permissionError = "重启失败，请从菜单栏退出，再打开当前这份 SpaceKeeper。"
            }
        }
    }

    @objc func login() {
        defer { refreshPermissions() }
        do {
            let service = SMAppService.mainApp
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch { status = "登录项设置失败：\(error.localizedDescription)" }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        func row(_ title: String, _ action: Selector? = nil, enabled: Bool = true, checked: Bool = false) {
            let button = NSMenuItem(title: title, action: action, keyEquivalent: "")
            button.target = self
            button.isEnabled = enabled && action != nil
            button.state = checked ? .on : .off
            menu.addItem(button)
        }
        refreshPermissions()
        row("打开主窗口", #selector(showMainWindow))
        menu.addItem(.separator())
        row(externalNames.isEmpty ? "SpaceKeeper" : externalNames.joined(separator: " + "))
        row(status)
        if let snapshot { row("共享布局 · \(snapshot.count) 个桌面 · \(snapshot.windows.count) 个窗口") }
        menu.addItem(.separator())
        if !authorized { row(permissionRequested ? "打开权限设置…" : "授权辅助功能…", #selector(authorize)) }
        row("接入外接屏时自动恢复", #selector(toggleAuto), checked: auto)
        row("立即记录当前布局", #selector(recordNow), enabled: ready)
        row("立即恢复", #selector(restoreNow), enabled: canRestore)
        let service = SMAppService.mainApp
        row(service.status == .requiresApproval ? "在系统设置中批准登录项…" : "登录时启动",
            #selector(login), checked: service.status == .enabled)
        menu.addItem(.separator())
        row("关于 SpaceKeeper", #selector(showAbout))
        row(updates.newTag.map { "查看新版本 \($0)…" } ?? "检查更新…",
            updates.newTag == nil ? #selector(checkUpdates) : #selector(showAbout))
        row("退出 SpaceKeeper", #selector(quit))
    }
}
