import SwiftUI

struct AboutView: View {
    @ObservedObject var updates: ReleaseUpdates
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 76, height: 76)
            Text("SpaceKeeper").font(.largeTitle.weight(.semibold))
            Text("版本 \(updates.version)（构建 \(updates.build)）").foregroundStyle(.secondary)
            Text("在不同外接屏之间恢复你的 Mac 桌面。")
            Divider()
            Text(updates.checking ? "正在检查 GitHub Releases…" : updates.message)
                .multilineTextAlignment(.center).font(.callout)
            HStack {
                Button("检查更新", action: updates.check).disabled(updates.checking)
                if let url = updates.releaseURL {
                    Link("查看并下载新版 ↗", destination: url)
                }
            }
            Toggle("每天自动检查更新", isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic))
                .toggleStyle(.switch).controlSize(.small)
            HStack {
                Link("GitHub 项目", destination: ReleaseUpdates.project)
                Text("·  GPL-3.0-only").foregroundStyle(.secondary)
            }.font(.caption)
        }
        .padding(24).frame(width: 370)
    }
}

struct AboutButton: View {
    @ObservedObject var updates: ReleaseUpdates
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            Label(updates.newTag.map { "有新版 \($0)" } ?? "关于", systemImage: "info.circle")
        }
    }
}
