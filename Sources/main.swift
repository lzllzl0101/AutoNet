import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var mainWindow: NSWindow?
    private var uiState: DashboardUIState?
    private let service = MonitorService.shared
    private let startInBackground: Bool

    init(startInBackground: Bool) {
        self.startInBackground = startInBackground
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if let existing = others.first {
                if !startInBackground {
                    existing.activate(options: [.activateIgnoringOtherApps])
                }
                NSApp.terminate(nil)
                return
            }
        }

        setupStatusItem()
        service.onStateChange = { [weak self] in
            self?.updateStatusMenu()
        }
        service.start()
        updateStatusMenu()

        if !startInBackground {
            showMainWindow()
        } else {
            NSApp.setActivationPolicy(.accessory)
            service.setWindowVisible(false)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        service.stop()
    }

    // MARK: - Window (Option 1 Low-Memory Lifecycle: create on demand, fully release on close)

    @objc func showMainWindow() {
        NSApp.setActivationPolicy(.regular)

        if mainWindow == nil {
            let ui = DashboardUIState()
            let contentView = DashboardView(service: service, ui: ui)
            let hosting = NSHostingController(rootView: contentView)
            let window = NSWindow(contentViewController: hosting)
            window.title = "AutoNet"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.uiState = ui
            self.mainWindow = window
        }

        service.setWindowVisible(true)
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        // Release the SwiftUI hosting hierarchy & Metal backing store immediately to keep idle RAM minimal.
        service.setWindowVisible(false)
        if let win = mainWindow {
            win.delegate = nil
            win.contentViewController = nil
        }
        mainWindow = nil
        uiState = nil
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: - Menu Bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let symbolName: String
        switch service.state {
        case .online: symbolName = "wifi"
        case .loginRequired: symbolName = "wifi.exclamationmark"
        case .unreachable: symbolName = "wifi.slash"
        case .checking, .loggingIn: symbolName = "arrow.triangle.2.circlepath"
        case .error: symbolName = "exclamationmark.triangle"
        case .unknown: symbolName = "wifi"
        }

        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "AutoNet") {
            img.isTemplate = true
            button.image = img
        } else {
            button.title = "AutoNet"
        }
        button.toolTip = "\(service.activeProfile.name)：\(service.state.title)"
    }

    private func updateStatusMenu() {
        updateStatusIcon()

        let menu = NSMenu()

        let profileLine = NSMenuItem(title: "网络：\(service.activeProfile.name)", action: nil, keyEquivalent: "")
        profileLine.isEnabled = false
        menu.addItem(profileLine)

        let statusLine = NSMenuItem(title: "状态：\(service.state.title)", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)

        if let st = service.portalStatus, !st.ip.isEmpty {
            let detail = (st.isOnline && st.usedFlowKB > 0)
                ? "IP：\(st.ip)  (\(st.formattedFlow))"
                : "IP：\(st.ip)"
            let ipLine = NSMenuItem(title: detail, action: nil, keyEquivalent: "")
            ipLine.isEnabled = false
            menu.addItem(ipLine)
        }

        menu.addItem(.separator())

        // Quick profile switch submenu
        if service.profiles.count > 1 {
            let switchItem = NSMenuItem(title: "切换网络", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for p in service.profiles {
                let item = NSMenuItem(title: p.name, action: #selector(menuSelectProfile(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = p.id
                item.state = (p.id == service.selectedProfileID) ? .on : .off
                sub.addItem(item)
            }
            switchItem.submenu = sub
            menu.addItem(switchItem)
            menu.addItem(.separator())
        }

        let loginItem = NSMenuItem(title: "立即连接", action: #selector(menuLogin), keyEquivalent: "l")
        loginItem.target = self
        loginItem.isEnabled = !service.isBusy
        menu.addItem(loginItem)

        let checkItem = NSMenuItem(title: "检查状态", action: #selector(menuCheck), keyEquivalent: "r")
        checkItem.target = self
        checkItem.isEnabled = !service.isBusy
        menu.addItem(checkItem)

        let reconnectItem = NSMenuItem(title: "重新连接", action: #selector(menuReconnect), keyEquivalent: "")
        reconnectItem.target = self
        reconnectItem.isEnabled = !service.isBusy
        menu.addItem(reconnectItem)

        let logoutItem = NSMenuItem(title: "断开连接", action: #selector(menuLogout), keyEquivalent: "")
        logoutItem.target = self
        logoutItem.isEnabled = !service.isBusy
        menu.addItem(logoutItem)

        menu.addItem(.separator())

        let autoTitle = (service.autoReconnectEnabled && !service.pausedAfterManualLogout && !service.pausedForCredentialError)
            ? "自动连接：已开启（点击暂停）"
            : "自动连接：已暂停（点击开启）"
        let toggleAuto = NSMenuItem(title: autoTitle, action: #selector(menuToggleAuto), keyEquivalent: "")
        toggleAuto.target = self
        menu.addItem(toggleAuto)

        let openItem = NSMenuItem(title: "打开 AutoNet...", action: #selector(showMainWindow), keyEquivalent: ",")
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 AutoNet", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func menuSelectProfile(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID {
            service.selectProfile(id)
            Task { await service.checkAndAutoLogin(trigger: "切换配置", allowAutoLogin: true) }
        }
    }

    @objc private func menuLogin() {
        Task { await service.manualLogin() }
    }

    @objc private func menuCheck() {
        Task { await service.checkOnly(trigger: "菜单栏检测") }
    }

    @objc private func menuReconnect() {
        Task { await service.reconnect() }
    }

    @objc private func menuLogout() {
        Task { await service.manualLogout(unbindMac: true) }
    }

    @objc private func menuToggleAuto() {
        if service.autoReconnectEnabled && !service.pausedAfterManualLogout && !service.pausedForCredentialError {
            service.autoReconnectEnabled = false
        } else {
            service.resumeAutoReconnect()
        }
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}

// MARK: - CLI & Entry Point

func runCLI(_ args: [String]) -> Never {
    let semaphore = DispatchSemaphore(value: 0)
    var exitCode: Int32 = 0

    Task {
        let client = PortalClient.shared
        let defaultProfile = NetworkProfile.defaultSZU()
        if args.contains("--status") {
            do {
                let st = try await client.checkStatus(profile: defaultProfile)
                print("online=\(st.isOnline) ip=\(st.ip) mac=\(st.mac) uid=\(st.uid) name=\(st.name) flow=\(st.formattedFlow) time=\(st.formattedTime)")
                exitCode = st.isOnline ? 0 : 2
            } catch {
                fputs("error: \(error.localizedDescription)\n", stderr)
                exitCode = 1
            }
        } else if args.contains("--self-test") {
            let sample = "   dr1002({\"result\":1,\"v46ip\":\"10.0.0.2\",\"olmac\":\"001122334455\",\"uid\":\"2026000001\",\"flow\":10240,\"time\":60})  "
            let parsed = try! PortalClient.parseJSONP(sample.data(using: .utf8)!)
            assert((parsed["result"] as? Int) == 1)
            assert(PortalClient.encodeURIComponent(",0,2026000001") == "%2C0%2C2026000001")
            assert(PortalClient.encodeURIComponent("a+b&c=d#e%f") == "a%2Bb%26c%3Dd%23e%25f")
            assert(PortalClient.ipToUInt32String("10.0.0.2") == "167772162")
            let p = NetworkProfile(
                id: UUID(),
                name: "Test",
                enabled: true,
                protocolType: .drcomEportal,
                ssid: "CampusWiFi",
                portalURL: "https://portal.example.edu.cn:8443",
                eportalPort: 801,
                accountPrefix: ",0,",
                accountSuffix: "",
                customMethod: .get,
                customBodyTemplate: "",
                customCheckURL: "",
                customLogoutURL: "",
                customSuccessKeyword: "",
                username: "1001"
            )
            assert(p.parsedEndpoint.scheme == "https")
            assert(p.parsedEndpoint.host == "portal.example.edu.cn")
            assert(p.parsedEndpoint.basePort == 8443)
            // Verify privacy-safe share code round-trip strips username/password
            let code = p.exportShareCode()!
            assert(code.hasPrefix("autonet://share/v1/"))
            let decoded = NetworkProfile.importFromShareCode(code)!
            assert(decoded.name == "Test" && decoded.portalURL == p.portalURL && decoded.username.isEmpty)
            // Verify Srun crypto primitives run cleanly and deterministically
            let hmd5 = PortalClient.srunHMACMD5(password: "secret", token: "123456")
            assert(hmd5.count == 32)
            let sha = PortalClient.srunSHA1("autonet-test")
            assert(sha.count == 40)
            let xenc = PortalClient.srunBase64(PortalClient.srunXEncode(str: "{\"username\":\"u\"}", key: "tok"))
            assert(!xenc.isEmpty)
            print("self-test passed")
            exitCode = 0
        }
        semaphore.signal()
    }

    semaphore.wait()
    exit(exitCode)
}

let arguments = CommandLine.arguments
if arguments.contains("--status") || arguments.contains("--self-test") {
    runCLI(arguments)
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let startBG = arguments.contains("--background")
        let delegate = AppDelegate(startInBackground: startBG)
        app.delegate = delegate
        app.run()
    }
}
