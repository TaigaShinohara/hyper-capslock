import Foundation
import HyperCapsLockCore
import Testing
@testable import HyperCapsLockApp

@Test("ガイドから別アプリへ出て、ガイドに戻るまで試用は完了しない")
func trialRequiresARealRoundTrip() {
    var journey = StarterTrialJourney()
    let selfTarget = journey.begin(from: "guide", to: "guide", guideID: "guide")
    let alreadyAtTarget = journey.begin(from: "editor", to: "editor", guideID: "guide")
    let outbound = journey.begin(from: "guide", to: "editor", guideID: "guide")
    #expect(!selfTarget && !alreadyAtTarget && outbound)
    journey.observe("guide", guideID: "guide")
    #expect(journey.phase == .openingTarget)
    journey.observe("editor", guideID: "guide")
    #expect(journey.phase == .awaitingReturn)
    journey.observe("other", guideID: "guide")
    #expect(journey.phase == .awaitingReturn)
    journey.observe("guide", guideID: "guide")
    #expect(journey.phase == .completed)
}

@MainActor
@Test("開発エディタがなくても実在する候補を優先し、候補ゼロなら未選択にする")
func chooseAnAvailableStarterApp() {
    let service = AppDiscoveryService()
    let editor = AppTarget(name: "テキストエディット", bundleIdentifier: "com.apple.TextEdit", path: "/some/TextEdit.app")
    #expect(service.recommendedDefaults(from: [editor]).slot1 == editor)
    #expect(service.recommendedDefaults(from: []).slot1 == .unassigned)
}

@MainActor
@Test("標準の探索先以外のアプリを確認し、削除やガイド自身を候補から除く")
func externalAppValidation() throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? files.removeItem(at: folder) }
    let service = AppDiscoveryService()

    func makeBundle(_ name: String, id: String, agentFlag: String = "0", backgroundOnly: String = "0") throws -> URL {
        let bundleURL = folder.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        let bin = contents.appendingPathComponent("MacOS", isDirectory: true)
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        let executable = bin.appendingPathComponent(name)
        try Data("#!/bin/sh\n".utf8).write(to: executable)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let info = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundlePackageType": "APPL",
                    "CFBundleExecutable": name, "LSUIElement": agentFlag, "LSBackgroundOnly": backgroundOnly]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return bundleURL
    }

    let editorURL = try makeBundle("Editor", id: "example.editor")
    #expect(service.target(at: editorURL)?.bundleIdentifier == "example.editor")
    let guideURL = try makeBundle("Guide", id: AppDiscoveryService.guideBundleID)
    #expect(service.target(at: guideURL) == nil)
    let agentURL = try makeBundle("Background", id: "example.agent", agentFlag: "YES")
    #expect(service.target(at: agentURL) == nil)
    #expect(service.target(at: agentURL, allowUIElement: true)?.bundleIdentifier == "example.agent")
    let daemonURL = try makeBundle("Daemon", id: "example.daemon", backgroundOnly: "1")
    #expect(service.target(at: daemonURL, allowUIElement: true) == nil)
    try files.removeItem(at: editorURL)
    #expect(service.target(at: editorURL) == nil)

    let nested = folder.appendingPathComponent("Utilities", isDirectory: true)
    try files.createDirectory(at: nested, withIntermediateDirectories: true)
    let nestedApp = try makeBundle("NestedEditor", id: "example.nested")
    let nestedDestination = nested.appendingPathComponent("NestedEditor.app", isDirectory: true)
    try files.moveItem(at: nestedApp, to: nestedDestination)
    let discovered = service.discoverInstalledApps(searchDirectories: [folder.path])
    #expect(discovered.contains { $0.bundleIdentifier == "example.nested" })
}

@MainActor
@Test("アプリアイコンはキャッシュされ、クリア後に再取得される")
func appIconsAreCachedUntilCleared() {
    let service = AppDiscoveryService()
    let target = AppTarget(name: "TestApp", bundleIdentifier: "example.missing.icon", path: "/nonexistent/TestApp.app")
    let first = service.icon(for: target)
    let second = service.icon(for: target)
    #expect(first === second)
    service.clearIconCache()
    let afterClear = service.icon(for: target)
    #expect(afterClear.size.width > 0)
}

@Test("状態に応じた監視タイマー間隔が省電力に調整される")
func runtimeCheckIntervalAdaptsToStatus() {
    #expect(AppState.runtimeCheckInterval(for: .waitingForPermission) == 1.0)
    #expect(AppState.runtimeCheckInterval(for: .running) == 2.0)
    #expect(AppState.runtimeCheckInterval(for: .waitingForInput) == 2.0)
    #expect(AppState.runtimeCheckInterval(for: .stopped) == 5.0)
    #expect(AppState.runtimeCheckInterval(for: .blocked("reason")) == 5.0)
    #expect(AppState.runtimeCheckInterval(for: .restorationFailed("reason")) == 5.0)
    #expect(AppState.runtimeCheckInterval(for: .stopped, voiceOverEnabled: true) == 1.0)
}
