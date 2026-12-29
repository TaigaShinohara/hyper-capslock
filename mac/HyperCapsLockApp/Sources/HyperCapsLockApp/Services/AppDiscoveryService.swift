import AppKit
import Foundation
import HyperCapsLockCore

/// インストール済みアプリケーションを検出し、切り替え候補を自動選定するサービス。
@MainActor
final class AppDiscoveryService {
    nonisolated static let guideBundleID = Bundle.main.bundleIdentifier ?? "com.taigashinohara.hyper-capslock"

    private nonisolated func flag(_ key: String, in bundle: Bundle) -> Bool {
        let value = bundle.object(forInfoDictionaryKey: key)
        return (value as? NSNumber)?.boolValue ?? (value as? NSString)?.boolValue ?? false
    }

    nonisolated func target(at url: URL, allowUIElement: Bool = false) -> AppTarget? {
        guard url.pathExtension.lowercased() == "app", let bundle = Bundle(url: url),
              let id = bundle.bundleIdentifier, id != Self.guideBundleID,
              bundle.executableURL.map({ FileManager.default.isExecutableFile(atPath: $0.path) }) == true,
              !flag("LSBackgroundOnly", in: bundle),
              allowUIElement || !flag("LSUIElement", in: bundle)
        else { return nil }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return AppTarget(name: name, bundleIdentifier: id, path: url.path)
    }

    private nonisolated func resolvedTarget(_ saved: AppTarget) -> AppTarget? {
        guard !saved.bundleIdentifier.isEmpty else { return nil }
        if let app = target(at: URL(fileURLWithPath: saved.path), allowUIElement: true), app.bundleIdentifier == saved.bundleIdentifier {
            return app
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: saved.bundleIdentifier),
              let app = target(at: url, allowUIElement: true), app.bundleIdentifier == saved.bundleIdentifier else { return nil }
        return app
    }

    /// ディスクを走査するため重い。メインスレッド以外から呼べる。
    /// `/Applications/Utilities` や Setapp のように、1〜2 段下のフォルダも見る。
    nonisolated func discoverInstalledApps(
        including savedTargets: [AppTarget] = [],
        searchDirectories: [String]? = nil
    ) -> [AppTarget] {
        let searchDirectories = searchDirectories ?? [
            "/Applications",
            "/Applications/Utilities",
            "/System/Applications",
            "/System/Applications/Utilities",
            NSString(string: "~/Applications").expandingTildeInPath,
        ]

        var targets: [String: AppTarget] = [:]

        for dir in searchDirectories {
            collectApps(in: URL(fileURLWithPath: dir, isDirectory: true), depth: 0, into: &targets)
        }
        for saved in savedTargets {
            if let app = resolvedTarget(saved) { targets[app.bundleIdentifier] = app }
        }
        return targets.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// 環境に合わせて Hyper+1 / 2 / 3 の初期おすすめアプリを選ぶ。
    func recommendedDefaults(from installedApps: [AppTarget]) -> (slot1: AppTarget, slot2: AppTarget, slot3: AppTarget) {
        let slot1 = firstMatch(
            bundleIDs: [
                KeyCodeCatalog.cursorBundleID,
                KeyCodeCatalog.vsCodeBundleID,
                "dev.zed.Zed",
                "com.apple.dt.Xcode",
                "com.apple.TextEdit",
                "com.apple.Safari",
                "com.apple.Terminal",
            ],
            in: installedApps
        ) ?? installedApps.first ?? .unassigned

        let slot2 = firstMatch(
            bundleIDs: [
                "com.google.Chrome",
                "company.thebrowser.Browser", // Arc
                "com.brave.Browser",
                "com.apple.Safari",
            ],
            in: installedApps
        ) ?? .unassigned

        let slot3 = firstMatch(
            bundleIDs: [
                "com.mitchellh.ghostty",
                "dev.warp.Warp-Stable",
                "com.googlecode.iterm2",
                "com.github.wez.wezterm",
                "com.apple.Terminal",
            ],
            in: installedApps
        ) ?? .unassigned

        return (slot1, slot2, slot3)
    }

    @discardableResult
    func activate(_ target: AppTarget) async -> Bool {
        guard !target.bundleIdentifier.isEmpty, target.bundleIdentifier != Self.guideBundleID else { return false }
        if let runningApp = NSRunningApplication.runningApplications(withBundleIdentifier: target.bundleIdentifier).first {
            return runningApp.isActive || runningApp.activate(options: [.activateAllWindows])
        }

        guard let app = resolvedTarget(target) else { return false }
        let url = URL(fileURLWithPath: app.path)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            return true
        } catch {
            return false
        }
    }

    private var iconCache: [String: NSImage] = [:]

    func clearIconCache() {
        iconCache.removeAll(keepingCapacity: true)
    }

    func icon(for target: AppTarget) -> NSImage {
        let key = "\(target.bundleIdentifier)|\(target.path)"
        if let cached = iconCache[key] {
            return cached
        }
        let resolved: NSImage
        if !target.path.isEmpty, FileManager.default.fileExists(atPath: target.path) {
            resolved = NSWorkspace.shared.icon(forFile: target.path)
        } else if !target.bundleIdentifier.isEmpty,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.bundleIdentifier) {
            resolved = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            resolved = NSWorkspace.shared.icon(for: .applicationBundle)
        }
        iconCache[key] = resolved
        return resolved
    }

    private nonisolated func collectApps(in directory: URL, depth: Int, into targets: inout [String: AppTarget]) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for itemURL in items {
            if itemURL.pathExtension == "app" {
                if let app = target(at: itemURL), targets[app.bundleIdentifier] == nil {
                    targets[app.bundleIdentifier] = app
                }
                continue
            }
            guard depth < 2 else { continue }
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: itemURL.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            collectApps(in: itemURL, depth: depth + 1, into: &targets)
        }
    }

    private func firstMatch(bundleIDs: [String], in apps: [AppTarget]) -> AppTarget? {
        for id in bundleIDs {
            if let found = apps.first(where: { $0.bundleIdentifier == id }) {
                return found
            }
        }
        return nil
    }
}
