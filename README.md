<p align="center"><img src="Resources/SpaceKeeper.png" width="96" alt="SpaceKeeper icon"></p>

# SpaceKeeper

**English** · [简体中文](README.zh-CN.md)

Take your Mac desktops from one external monitor to another. If your editor was on the second desktop at the lab, SpaceKeeper puts its still-open window on the second desktop of your monitor at home. You keep using Mission Control and the usual trackpad gestures.

## Requirements and installation

SpaceKeeper is designed for a MacBook with **one external monitor at a time**. The current binary targets Apple Silicon and macOS 26 or later. Cross-desktop moves depend on private macOS interfaces. SpaceKeeper checks their availability at runtime, and compatibility can vary by system release. The app interface is currently in Simplified Chinese.

1. Download `SpaceKeeper.zip` from [Releases](https://github.com/xiaokaimao/SpaceKeeper/releases) when a binary is available, unzip it, and move the app to Applications. You can also build from source below. The project's default build is ad-hoc signed.
2. In **System Settings → Desktop & Dock → Mission Control**, turn on **Displays have separate Spaces**. Log out and back in if macOS requests it. To keep desktop numbers stable, turn off automatic rearrangement based on recent use.
3. Connect your display, open SpaceKeeper, and click **授权辅助功能…** to grant Accessibility access. It uses this permission to move windows and add missing desktops through Mission Control.
4. Arrange your windows. SpaceKeeper records automatically. Once the main window shows **已记录**, you can disconnect. When you attach the next monitor, it restores the saved desktop assignments.

## Everyday use

The main window shows the connected monitor, saved desktops, apps, and window counts. Closing the window keeps the menu bar app running. Open it again from the menu or Finder.

- SpaceKeeper checks the layout every 20 seconds and shortly after a desktop switch. Click **立即记录** to save immediately before unplugging.
- It pauses recording when the external display disconnects or several external displays are connected. On reconnection it adds missing ordinary desktops, keeps extra desktops, and checks each window's desktop after moving it.
- Restoration covers still-open, identifiable windows on one ordinary desktop. Full-screen, Split View, minimized, and all-desktops windows are skipped. Relaunched apps and reopened windows have new identities. macOS manages window sizes and positions.
- If a restore is incomplete, the saved layout is retained. Click **立即恢复** to retry. If Mission Control cannot add a desktop, add it manually on the external monitor and retry.
- The shared record is local to your Mac at `~/Library/Application Support/SpaceKeeper/shared-layout.json`. It contains app identifiers, process and window IDs, process start times, and desktop numbers.

## Versions and updates

Open **关于** (About) in the main window or menu bar to see the installed version and build number. While running, the app checks this repository's latest public stable GitHub Release daily. You can turn this off or check manually. When an update is available, follow the link to read the release notes, download the ZIP, quit the app, and replace it in Applications. The update request contains no layout data.

## Build and test

On macOS, install Xcode Command Line Tools and run:

```sh
make
make test
make diagnose
```

The build uses Apple frameworks and produces `build/SpaceKeeper.app` and `build/SpaceKeeper.zip` for the current CPU architecture. Diagnostics report the current process's Accessibility permission, available interfaces, and desktop counts. Permission status can differ between Terminal and Finder launches.

For an optional live test, run `make fixture` in an authorized GUI session with the built-in display and at least two ordinary desktops on the external monitor. It creates a temporary window, moves it to an existing background desktop, verifies its position and membership, tests recording and repeated restore, then closes it.

To publish an update, increment `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`, rebuild, and attach `build/SpaceKeeper.zip` to a public GitHub Release at the matching source commit. Use a numeric tag such as `v1.3.0` that matches the app version and mark the release as **Latest**. Drafts, prereleases, and standalone Git tags do not trigger an update.

## License

GPL-3.0-only. SpaceKeeper adapts selected components of LayoutKeeper. [Attribution](NOTICE.md) · [License](LICENSE)
