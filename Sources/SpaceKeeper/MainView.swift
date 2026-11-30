import SwiftUI
import ServiceManagement

@MainActor
struct MainView: View {
    @ObservedObject var app: KeeperApp

    private var displayName: String {
        switch app.externalNames.count {
        case 0: return "等待连接显示器"
        case 1, 2: return app.externalNames.joined(separator: " + ")
        default: return "已连接多台外接屏"
        }
    }

    var body: some View {
        Group {
            if app.authorized {
                dashboard
            } else {
                permissionPrompt
            }
        }
        .frame(minWidth: 590, minHeight: 485)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var permissionPrompt: some View {
        VStack(spacing: 18) {
            Image(systemName: "accessibility")
                .font(.system(size: 52, weight: .medium))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("允许 SpaceKeeper 管理窗口")
                .font(.system(size: 26, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text("在系统设置的「辅助功能」中开启 SpaceKeeper，\n即可自动记录和恢复外接屏的桌面布局。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button(action: app.authorize) {
                Text(app.permissionRequested ? "打开权限设置…" : "授权辅助功能…")
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 4)
            if app.permissionRequested {
                Text("当前应用：\(Bundle.main.bundleURL.path)")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Button(app.relaunching ? "正在重新启动…" : "已开启权限？重新启动并检测", action: app.restartAndCheckPermission)
                .buttonStyle(.link)
                .disabled(app.relaunching)
            if let error = app.permissionError {
                Text(error).font(.callout).multilineTextAlignment(.center)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            // Refresh while System Settings is in front, even before SpaceKeeper regains focus.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                app.refreshAccessibility()
            }
        }
    }

    private var dashboard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 7) {
                    Label("外接显示器", systemImage: "display")
                        .foregroundStyle(.white.opacity(0.8)).font(.subheadline)
                    Text(displayName).font(.system(size: 29, weight: .semibold))
                        .lineLimit(2).foregroundStyle(.white)
                    HStack(spacing: 7) {
                        if app.restoring { ProgressView().controlSize(.small).tint(.white) }
                        Text(app.status).font(.callout).foregroundStyle(.white.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
                Spacer(minLength: 0)
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().interpolation(.high).frame(width: 90, height: 90)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
            .background(LinearGradient(colors: [Color(red: 0.14, green: 0.16, blue: 0.31),
                                                Color(red: 0.22, green: 0.19, blue: 0.42)],
                                       startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 17))

            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("共享布局").font(.title2.bold())
                    if let pair = app.snapshot?.pair {
                        Text(pair.map { "\($0.name) · \($0.count) 个桌面" }.joined(separator: "   /   "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let layout = app.snapshot {
                    Text("\(layout.count) 个桌面 · \(layout.windows.count) 个窗口")
                        .foregroundStyle(.secondary).font(.callout)
                }
            }

            Group {
                if let layout = app.snapshot {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(0..<layout.count, id: \.self) { slot in
                                desktopRow(slot, layout: layout)
                                if slot < layout.count - 1 { Divider().padding(.leading, 53) }
                            }
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "rectangle.on.rectangle")
                            .font(.title).foregroundStyle(.secondary)
                        Text("还没有布局记录").font(.headline)
                        Text("接入外接屏后，会自动记录当前桌面。")
                            .foregroundStyle(.secondary).font(.callout)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.09)))
            .layoutPriority(1)

            HStack(spacing: 12) {
                Button { app.recordNow() } label: { Label("立即记录", systemImage: "square.and.arrow.down") }
                    .disabled(!app.ready)
                Button { app.restoreNow() } label: { Label("立即恢复", systemImage: "arrow.counterclockwise") }
                    .buttonStyle(.borderedProminent).disabled(!app.canRestore)
            }
            .controlSize(.large)

            Divider()
            HStack(spacing: 24) {
                Toggle("接屏时自动恢复", isOn: Binding(get: { app.auto }, set: { _ in app.toggleAuto() }))
                if app.loginStatus == .requiresApproval {
                    Button("批准登录项…", action: app.login)
                } else {
                    Toggle("登录时启动", isOn: Binding(get: { app.loginStatus == .enabled }, set: { _ in app.login() }))
                }
                Spacer()
                AboutButton(updates: app.updates, open: app.showAbout)
            }
            .toggleStyle(.switch).controlSize(.small)
        }
        .padding(22)
    }

    private func desktopRow(_ slot: Int, layout: Layout) -> some View {
        let windows = layout.windows.filter { $0.slot == slot }
        let bundles = Set(windows.map(\.key.bundle))
        let names = bundles.map { bundle in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)?
                .deletingPathExtension().lastPathComponent ?? bundle
        }.sorted().joined(separator: "、")
        return HStack(spacing: 12) {
            Image(systemName: "macwindow").font(.system(size: 18, weight: .medium))
                .foregroundStyle(.indigo).frame(width: 32, height: 32)
                .background(.indigo.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text("桌面 \(slot + 1)").font(.headline)
                Text(names.isEmpty ? "空桌面" : names).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail).help(names)
            }
            Spacer()
            Text("\(windows.count) 个窗口").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}
