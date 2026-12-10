import AppKit
import Foundation
@testable import CrossToolApp
import Testing

@Suite("Application bundle configuration")
struct ApplicationBundleConfigurationTests {
    @Test("Chinese display branding preserves the installed application identity")
    func sourceInfoPlistUsesOnePawBrandWithoutResettingIdentity() throws {
        let info = try sourceInfoPlist()
        #expect(ApplicationBrand.displayName == "一镜")
        #expect(info["CFBundleName"] as? String == ApplicationBrand.displayName)
        #expect(info["CFBundleDisplayName"] as? String == ApplicationBrand.displayName)
        #expect(info["CFBundleIdentifier"] as? String == "com.cross.crosstool")
        #expect(info["CFBundleExecutable"] as? String == "CrossToolApp")
        for key in ["NSLocalNetworkUsageDescription", "NSScreenCaptureUsageDescription"] {
            let description = try #require(info[key] as? String)
            #expect(description.contains("一镜"))
            #expect(!description.contains("Crosio"))
        }
    }

    @Test("The browser sharing page uses the Chinese product name")
    func sharingWebPageUsesOnePawBrand() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let html = try String(contentsOf: root.appendingPathComponent(
            "Sources/CrossToolApp/Resources/Web/index.html"
        ), encoding: .utf8)
        #expect(html.contains("<title>一镜 · 局域网快传</title>"))
        #expect(html.contains("由一镜提供") || html.contains("由 一镜 提供"))
        #expect(html.contains("链接带有共享访问码"))
        #expect(!html.contains("临时访问码"))
        #expect(!html.contains("Crosio"))

        let script = try String(contentsOf: root.appendingPathComponent(
            "Sources/CrossToolApp/Resources/Web/app.js"
        ), encoding: .utf8)
        #expect(script.contains("if (initial || linkExpired)"))
        #expect(script.contains("function expireLink()"))
        #expect(script.components(separatedBy: "expireLink();").count == 4)
        #expect(script.contains("if (state.linkExpired) return"))
        #expect(script.contains("state.linkExpired = true"))
        #expect(script.contains("elements.refreshButton.disabled = !state.interactionEnabled"))
        #expect(script.contains("等待新的共享链接"))
    }

    @Test("The approved OnePaw artwork is packaged as a multi-resolution application icon")
    func sourceAppIconContainsDesktopAndRetinaSizes() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let info = try sourceInfoPlist()
        #expect(info["CFBundleIconFile"] as? String == "AppIcon.icns")
        #expect(info["CFBundleIdentifier"] as? String == "com.cross.crosstool")

        let artworkData = try Data(contentsOf: root
            .appendingPathComponent("Resources/Brand/OnePane-AppIcon.png"))
        let artwork = try #require(NSBitmapImageRep(data: artworkData))
        #expect(artwork.pixelsWide == artwork.pixelsHigh)
        #expect(artwork.pixelsWide >= 1024)

        let icon = try #require(NSImage(contentsOf: root
            .appendingPathComponent("Resources/AppIcon.icns")))
        let sizes = Set(icon.representations.map(\.pixelsWide))
        #expect(Set([16, 32, 64, 128, 256, 512, 1024]).isSubset(of: sizes))
        #expect(icon.representations.allSatisfy { $0.pixelsWide == $0.pixelsHigh })
    }

    @Test("OnePaw is a UI-element app without becoming background-only")
    func sourceInfoPlistUsesUIElementPresentation() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let infoPlistURL = projectRoot
            .appendingPathComponent("Resources", isDirectory: true)
            .appendingPathComponent("Info.plist", isDirectory: false)

        let data = try Data(contentsOf: infoPlistURL)
        let info = try #require(
            PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any]
        )

        #expect(info["LSUIElement"] as? Bool == true)
        if let backgroundOnlyValue = info["LSBackgroundOnly"] {
            let backgroundOnly = try #require(backgroundOnlyValue as? Bool)
            #expect(backgroundOnly == false)
        }
    }

    @Test("OnePaw is an alternate Open With handler for images")
    func sourceInfoPlistRegistersImageDocuments() throws {
        let info = try sourceInfoPlist()
        let documentTypes = try #require(info["CFBundleDocumentTypes"] as? [[String: Any]])
        #expect(documentTypes.count == 1)
        let imageType = try #require(documentTypes.first)

        #expect(imageType["CFBundleTypeName"] as? String == "图片")
        #expect(imageType["CFBundleTypeRole"] as? String == "Viewer")
        #expect(imageType["LSHandlerRank"] as? String == "Alternate")
        #expect(imageType["LSItemContentTypes"] as? [String] == ["public.image"])
        #expect(imageType["NSDocumentClass"] == nil)
    }

    @MainActor
    @Test("Image open requests wait for the app model and preserve their order")
    func imageOpenRequestBrokerQueuesColdLaunchRequests() throws {
        let broker = ImageOpenRequestBroker()
        let first = URL(fileURLWithPath: "/tmp/first.png")
        let second = URL(fileURLWithPath: "/tmp/second.jpg")
        let third = URL(fileURLWithPath: "/tmp/third.heic")
        let remote = URL(string: "https://example.com/not-a-file.png")!
        var deliveries: [[URL]] = []

        broker.receive([first, remote])
        broker.receive([second])
        #expect(deliveries.isEmpty)

        broker.install { deliveries.append($0) }
        broker.receive([third])
        broker.receive([remote])

        #expect(deliveries == [[first, second], [third]])
    }

    @Test("Only a normal app launch requests the main window")
    func launchPolicyKeepsServicesAndLoginItemsInTheBackground() {
        #expect(ApplicationLaunchPolicy.shouldPresentMainWindow(isDefaultLaunch: true))
        #expect(!ApplicationLaunchPolicy.shouldPresentMainWindow(isDefaultLaunch: false))
        #expect(!ApplicationLaunchPolicy.shouldPresentMainWindow(isDefaultLaunch: nil))
    }

    @MainActor
    @Test("Activation policy shows a Dock icon while the main window or editor is open and returns to accessory mode when closed")
    func activationPolicyTracksVisiblePrimaryWindows() {
        #expect(
            MainWindowActivationPolicy.desiredPolicy(
                hasActiveMainWindow: true,
                hasActiveScreenshotEditor: false
            ) == .regular
        )
        #expect(
            MainWindowActivationPolicy.desiredPolicy(
                hasActiveMainWindow: false,
                hasActiveScreenshotEditor: true
            ) == .regular
        )
        #expect(
            MainWindowActivationPolicy.desiredPolicy(
                hasActiveMainWindow: false,
                hasActiveScreenshotEditor: false
            ) == .accessory
        )
    }

    @MainActor
    @Test("A cold-launch main-window request waits for the app model")
    func mainWindowBrokerQueuesAndCoalescesColdLaunchRequests() {
        let broker = MainWindowOpenRequestBroker()
        var deliveries = 0

        broker.receive()
        broker.receive()
        #expect(deliveries == 0)

        broker.install { deliveries += 1 }
        #expect(deliveries == 1)

        broker.receive()
        #expect(deliveries == 2)
    }

    @MainActor
    @Test("An unhandled Escape closes the retained OnePaw main window")
    func escapeCancelOperationClosesRetainedMainWindow() {
        _ = NSApplication.shared
        let window = makeMainWindow()
        defer { window.orderOut(nil) }

        window.orderFront(nil)
        #expect(window.isVisible)

        window.cancelOperation(nil)

        #expect(!window.isVisible)
        #expect(!window.isReleasedWhenClosed)
    }

    @MainActor
    @Test("Escape leaves the main window visible while a sheet is attached")
    func escapeCancelOperationDefersToAttachedSheet() {
        _ = NSApplication.shared
        let window = makeMainWindow()
        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        defer {
            if window.attachedSheet === sheet {
                window.endSheet(sheet)
            }
            sheet.orderOut(nil)
            window.orderOut(nil)
        }

        window.orderFront(nil)
        window.beginSheet(sheet)
        #expect(window.attachedSheet === sheet)

        window.cancelOperation(nil)

        #expect(window.isVisible)
        #expect(window.attachedSheet === sheet)
    }

    @Test("Main app keeps NSServices off its UI bundle while the LSBackgroundOnly helper serves Finder copy-path")
    func helperInfoPlistRegistersBackgroundOnlyCopyPathService() throws {
        let mainInfo = try sourceInfoPlist()
        #expect(mainInfo["NSServices"] == nil)

        let helperInfo = try helperInfoPlist()
        #expect(helperInfo["LSBackgroundOnly"] as? Bool == true)
        #expect(helperInfo["CFBundleIdentifier"] as? String == "com.cross.crosstool.copypath")
        #expect(helperInfo["CFBundleExecutable"] as? String == "CopyPathServiceHelper")

        let services = try #require(helperInfo["NSServices"] as? [[String: Any]])
        #expect(services.count == 1)
        let service = try #require(services.first)
        let title = try #require(service["NSMenuItem"] as? [String: String])
        #expect(title["default"] == "复制路径")
        #expect(service["NSMessage"] as? String == "copyPaths")
        #expect(service["NSPortName"] as? String == helperInfo["CFBundleName"] as? String)
        #expect(service["NSSendTypes"] as? [String] == ["public.file-url", "NSFilenamesPboardType"])
        #expect(service["NSSendFileTypes"] as? [String] == ["public.item"])
        let context = try #require(service["NSRequiredContext"] as? [String: String])
        #expect(context["NSApplicationIdentifier"] == "com.apple.finder")
        #expect(service["NSReturnTypes"] == nil)
        #expect(service["NSKeyEquivalent"] == nil)
    }

    @Test("Silent service reopen guard suppresses only immediate reopen events after a legacy service call")
    func silentServiceReopenGuardSuppressesWithinWindowOnly() {
        var guardState = SilentServiceReopenGuard(suppressionWindow: 1.5)
        #expect(!guardState.shouldSuppressReopen(at: 100.0))

        guardState.recordServiceHandled(at: 100.0)
        #expect(guardState.shouldSuppressReopen(at: 100.0))
        #expect(guardState.shouldSuppressReopen(at: 101.4))
        #expect(!guardState.shouldSuppressReopen(at: 101.6))
    }

    @MainActor
    @Test("TemporarilyHiddenAppWindows remembers whether app was active so background shortcuts do not pull main window forward")
    func temporarilyHiddenAppWindowsTracksActiveState() {
        _ = NSApplication.shared
        let window = makeMainWindow()
        defer { window.orderOut(nil) }

        window.orderFront(nil)
        #expect(window.isVisible)

        let backgroundScope = TemporarilyHiddenAppWindows(
            windows: [window],
            appWasActive: false
        )
        #expect(!backgroundScope.appWasActiveAtHide)
        #expect(!window.isVisible)

        backgroundScope.restore()
        #expect(window.isVisible)
    }

    @MainActor
    @Test("AppKit main menu provides Settings, Edit, and Window shortcuts without a SwiftUI Settings scene")
    func mainMenuProvidesStandardShortcuts() throws {
        let delegate = OnePawApplicationDelegate()
        let mainMenu = delegate.makeMainMenu()
        #expect(mainMenu.items.count == 3)

        let appItems = try #require(mainMenu.items[0].submenu?.items)
        #expect(appItems.contains { $0.keyEquivalent == "," })
        #expect(appItems.contains { $0.keyEquivalent == "q" })

        let editItems = try #require(mainMenu.items[1].submenu?.items)
        #expect(editItems.contains { $0.keyEquivalent == "c" })
        #expect(editItems.contains { $0.keyEquivalent == "v" })
        #expect(editItems.contains { $0.keyEquivalent == "a" })
        #expect(editItems.contains { $0.keyEquivalent == "z" })

        let windowItems = try #require(mainMenu.items[2].submenu?.items)
        #expect(windowItems.contains { $0.keyEquivalent == "w" })
    }

    @MainActor
    @Test("OnePawMainWindow keeps cursor alignment across shorter secondary displays without yanking window bottom upward")
    func mainWindowConstrainFrameDoesNotYankAcrossShorterSecondaryDisplay() {
        let secondaryVisible = NSRect(x: 2560, y: 323, width: 1728, height: 1084)
        let draggedFrame = NSRect(x: 2700, y: 200, width: 980, height: 740)

        let constrained = OnePawMainWindow.constrainedFrame(
            draggedFrame,
            visibleFrame: secondaryVisible
        )
        #expect(constrained == draggedFrame)

        // Still prevents the titlebar from hiding under the menu bar.
        let aboveMenuBar = NSRect(x: 2700, y: 800, width: 980, height: 740)
        let clampedTop = OnePawMainWindow.constrainedFrame(
            aboveMenuBar,
            visibleFrame: secondaryVisible
        )
        #expect(clampedTop.maxY == secondaryVisible.maxY)
    }

    @MainActor
    @Test("OnePawMainWindow avoids transparent titlebar and fullSizeContentView to prevent cross-display drag jumps")
    func mainWindowAvoidsTransparentTitlebarDragJumpTrigger() {
        #expect(!OnePawMainWindow.prefersTransparentTitlebar)
        #expect(!OnePawMainWindow.preferredStyleMask.contains(.fullSizeContentView))
        #expect(OnePawMainWindow.preferredStyleMask.contains(.titled))
        #expect(OnePawMainWindow.preferredStyleMask.contains(.resizable))
    }

    private func sourceInfoPlist() throws -> [String: Any] {
        try loadResourcePlist(named: "Info.plist")
    }

    private func helperInfoPlist() throws -> [String: Any] {
        try loadResourcePlist(named: "CopyPathServiceHelper-Info.plist")
    }

    private func loadResourcePlist(named fileName: String) throws -> [String: Any] {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let infoPlistURL = projectRoot
            .appendingPathComponent("Resources", isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
        let data = try Data(contentsOf: infoPlistURL)
        return try #require(
            PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any]
        )
    }

    @MainActor
    private func makeMainWindow() -> OnePawMainWindow {
        let window = OnePawMainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        return window
    }
}
