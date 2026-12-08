import Foundation
import Testing
@testable import CrossToolApp

@Suite("Permission assistant and safe relauncher")
struct AppRelauncherTests {
    @Test("Builds safe positional relaunch arguments only for .app bundles")
    func buildsSafePositionalArguments() {
        let appURL = URL(fileURLWithPath: "/Applications/My Tools/一镜.app")
        let args = AppRelauncher.relaunchArguments(pid: 4242, bundleURL: appURL)
        #expect(args != nil)
        #expect(args?.first == "-c")
        #expect(args?.count == 5)
        let script = args?[1] ?? ""
        #expect(script.contains("/usr/bin/open -n \"$app\""))
        #expect(script.contains("if kill -0 \"$pid\" 2>/dev/null; then"))
        #expect(args?.suffix(2).map { $0 } == ["4242", "/Applications/My Tools/一镜.app"])

        let binaryURL = URL(fileURLWithPath: "/tmp/.build/debug/CrossToolApp")
        #expect(AppRelauncher.relaunchArguments(pid: 4242, bundleURL: binaryURL) == nil)
    }

    @Test("Pending main-window reopen flag is single-shot")
    func reopenFlagIsConsumedOnce() throws {
        let suiteName = "app-relauncher-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(!AppRelauncher.consumePendingMainWindowReopen(from: defaults))
        defaults.set(true, forKey: AppRelauncher.reopenMainWindowDefaultsKey)
        #expect(AppRelauncher.consumePendingMainWindowReopen(from: defaults))
        #expect(!AppRelauncher.consumePendingMainWindowReopen(from: defaults))
    }
}
