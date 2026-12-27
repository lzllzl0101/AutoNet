import AppKit
import Combine
import Foundation
import Network

struct LogEntry: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let level: Level
    let message: String

    enum Level: String {
        case info = "INFO"
        case success = "OK"
        case warning = "WARN"
        case error = "ERR"
    }

    var timeString: String {
        Self.formatter.string(from: timestamp)
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

@MainActor
final class MonitorService: ObservableObject {
    static let shared = MonitorService()

    // MARK: - Multi-Network Profiles
    @Published var profiles: [NetworkProfile] = []
    @Published var selectedProfileID: UUID

    var activeProfile: NetworkProfile {
        if let found = profiles.first(where: { $0.id == selectedProfileID }) {
            return found
        }
        return profiles.first ?? NetworkProfile.defaultSZU()
    }

    // MARK: - Live State
    @Published var state: ConnectionState = .unknown
    @Published var portalStatus: PortalStatus?
    @Published var internetReachable: Bool? = nil
    @Published var currentSSID: String? = nil
    @Published var lastCheckTime: Date?
    @Published var lastMessage: String = "尚未检测"
    @Published var isBusy: Bool = false
    @Published var pausedForCredentialError: Bool = false
    @Published var pausedAfterManualLogout: Bool = false
    @Published var logs: [LogEntry] = []
    @Published var nextCheckCountdown: Int? = nil

    // MARK: - User Configurable Timing & Behavior
    @Published var autoReconnectEnabled: Bool {
        didSet {
            defaults.set(autoReconnectEnabled, forKey: Keys.autoReconnect)
            if autoReconnectEnabled {
                pausedAfterManualLogout = false
                pausedForCredentialError = false
            }
            restartPollTimer()
            onStateChange?()
        }
    }

    /// 0 means periodic polling is disabled (event-driven or manual only).
    @Published var checkIntervalSeconds: Int {
        didSet {
            let clamped = checkIntervalSeconds == 0 ? 0 : max(5, min(86400, checkIntervalSeconds))
            if clamped != checkIntervalSeconds {
                checkIntervalSeconds = clamped
                return
            }
            defaults.set(checkIntervalSeconds, forKey: Keys.checkInterval)
            restartPollTimer()
            onStateChange?()
        }
    }

    @Published var checkOnNetworkChange: Bool {
        didSet {
            defaults.set(checkOnNetworkChange, forKey: Keys.checkOnNetworkChange)
            configureNetworkMonitor()
        }
    }

    @Published var checkOnWake: Bool {
        didSet {
            defaults.set(checkOnWake, forKey: Keys.checkOnWake)
        }
    }

    @Published var dailyScheduleEnabled: Bool {
        didSet {
            defaults.set(dailyScheduleEnabled, forKey: Keys.dailyScheduleEnabled)
            onStateChange?()
        }
    }

    @Published var dailyScheduleHour: Int {
        didSet { defaults.set(dailyScheduleHour, forKey: Keys.dailyScheduleHour) }
    }

    @Published var dailyScheduleMinute: Int {
        didSet { defaults.set(dailyScheduleMinute, forKey: Keys.dailyScheduleMinute) }
    }

    @Published var dailyScheduleForceRelogin: Bool {
        didSet { defaults.set(dailyScheduleForceRelogin, forKey: Keys.dailyScheduleForceRelogin) }
    }

    @Published var launchAtLogin: Bool = false

    var onStateChange: (() -> Void)?

    // MARK: - Private (Low-memory managed timers & monitors)
    private let defaults = UserDefaults.standard
    private let client = PortalClient.shared
    private var pollTimer: Timer?
    private var dailyTimer: Timer?
    private var countdownTimer: Timer?
    private var isWindowVisible: Bool = false
    private var nextPollDate: Date?
    private var lastDailyTriggerKey: String = ""
    private var pathMonitor: NWPathMonitor?
    private let pathQueue = DispatchQueue(label: "app.autonet.mac.network")
    private var networkDebounceWork: DispatchWorkItem?
    private var wakeObserver: NSObjectProtocol?
    private var hasReceivedInitialPath = false
    private let logFileURL: URL

    private enum Keys {
        static let profiles = "szu_network_profiles_v1"
        static let selectedProfileID = "szu_selected_profile_id_v1"
        static let autoReconnect = "szu_auto_reconnect"
        static let checkInterval = "szu_check_interval_seconds"
        static let checkOnNetworkChange = "szu_check_on_network_change"
        static let checkOnWake = "szu_check_on_wake"
        static let dailyScheduleEnabled = "szu_daily_schedule_enabled"
        static let dailyScheduleHour = "szu_daily_schedule_hour"
        static let dailyScheduleMinute = "szu_daily_schedule_minute"
        static let dailyScheduleForceRelogin = "szu_daily_schedule_force_relogin"
    }

    private init() {
        self.logFileURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/AutoNet.log")

        defaults.register(defaults: [
            Keys.autoReconnect: true,
            Keys.checkInterval: 60,
            Keys.checkOnNetworkChange: true,
            Keys.checkOnWake: true,
            Keys.dailyScheduleEnabled: false,
            Keys.dailyScheduleHour: 5,
            Keys.dailyScheduleMinute: 0,
            Keys.dailyScheduleForceRelogin: false
        ])

        // Load saved profiles, or seed ready-to-use campus defaults (dorm + teaching area) for zero-setup first launch
        var loaded: [NetworkProfile] = []
        if let data = defaults.data(forKey: Keys.profiles),
           let decoded = try? JSONDecoder().decode([NetworkProfile].self, from: data),
           !decoded.isEmpty {
            loaded = decoded
        } else {
            loaded = [
                NetworkProfile.defaultSZU(),
                NetworkProfile.defaultSZUTeaching()
            ]
        }

        let storedID = defaults.string(forKey: Keys.selectedProfileID).flatMap(UUID.init(uuidString:))
        let resolvedID = loaded.first(where: { $0.id == storedID })?.id ?? loaded[0].id

        self.profiles = loaded
        self.selectedProfileID = resolvedID
        self.autoReconnectEnabled = defaults.bool(forKey: Keys.autoReconnect)
        self.checkIntervalSeconds = defaults.integer(forKey: Keys.checkInterval)
        self.checkOnNetworkChange = defaults.bool(forKey: Keys.checkOnNetworkChange)
        self.checkOnWake = defaults.bool(forKey: Keys.checkOnWake)
        self.dailyScheduleEnabled = defaults.bool(forKey: Keys.dailyScheduleEnabled)
        self.dailyScheduleHour = defaults.integer(forKey: Keys.dailyScheduleHour)
        self.dailyScheduleMinute = defaults.integer(forKey: Keys.dailyScheduleMinute)
        self.dailyScheduleForceRelogin = defaults.bool(forKey: Keys.dailyScheduleForceRelogin)
        self.launchAtLogin = LaunchAgentManager.shared.isEnabled

        persistProfiles()
    }

    // MARK: - Lifecycle & Low-Memory Window Hooks

    func start() {
        currentSSID = PortalClient.currentWiFiSSID()
        log(.info, "AutoNet 自动连接服务已启动（已加载 \(profiles.count) 个网络配置）")
        configureNetworkMonitor()
        configureWakeObserver()
        restartPollTimer()
        startDailyTimer()

        Task {
            await checkAndAutoLogin(trigger: "启动自检", allowAutoLogin: true)
        }
    }

    func stop() {
        pollTimer?.invalidate()
        dailyTimer?.invalidate()
        countdownTimer?.invalidate()
        pathMonitor?.cancel()
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            wakeObserver = nil
        }
    }

    /// Runs the 1-second UI countdown timer ONLY while the main window is open (zero idle wakeups in background).
    func setWindowVisible(_ visible: Bool) {
        isWindowVisible = visible
        if visible {
            currentSSID = PortalClient.currentWiFiSSID()
            startCountdownTimerIfNeeded()
        } else {
            countdownTimer?.invalidate()
            countdownTimer = nil
        }
    }

    // MARK: - Profile Management

    func hasCredentials(for profile: NetworkProfile) -> Bool {
        !profile.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && KeychainStore.shared.hasPassword(for: profile.id)
    }

    func selectProfile(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        selectedProfileID = id
        defaults.set(id.uuidString, forKey: Keys.selectedProfileID)
        pausedForCredentialError = false
        onStateChange?()
    }

    func upsertProfile(_ profile: NetworkProfile, newPassword: String?) -> String? {
        var updated = profile
        updated.name = updated.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if updated.name.isEmpty { return "请输入配置名称" }

        updated.portalURL = updated.portalURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if updated.portalURL.isEmpty || updated.portalURL == "http://" || updated.portalURL == "https://" {
            return "请输入该网络的认证网址（如 http://172.30.255.42）"
        }

        updated.username = updated.username.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.ssid = updated.ssid.trimmingCharacters(in: .whitespacesAndNewlines)

        if let pwd = newPassword, !pwd.isEmpty {
            do {
                try KeychainStore.shared.savePassword(pwd, for: updated.id)
            } catch {
                log(.error, error.localizedDescription)
                return error.localizedDescription
            }
        }

        if let idx = profiles.firstIndex(where: { $0.id == updated.id }) {
            profiles[idx] = updated
        } else {
            profiles.append(updated)
        }

        selectedProfileID = updated.id
        defaults.set(updated.id.uuidString, forKey: Keys.selectedProfileID)
        pausedForCredentialError = false
        persistProfiles()
        log(.success, "已保存网络配置「\(updated.name)」（\(updated.displayEndpoint)）")
        onStateChange?()
        return nil
    }

    func toggleProfileEnabled(_ id: UUID, enabled: Bool) {
        guard let idx = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[idx].enabled = enabled
        persistProfiles()
        onStateChange?()
    }

    func deleteProfile(_ id: UUID) {
        guard profiles.count > 1 else { return }
        if let target = profiles.first(where: { $0.id == id }) {
            log(.warning, "已删除网络配置「\(target.name)」")
        }
        KeychainStore.shared.deletePassword(for: id)
        profiles.removeAll { $0.id == id }
        if selectedProfileID == id, let first = profiles.first {
            selectedProfileID = first.id
            defaults.set(first.id.uuidString, forKey: Keys.selectedProfileID)
        }
        persistProfiles()
        onStateChange?()
    }

    func clearPassword(for id: UUID) {
        KeychainStore.shared.deletePassword(for: id)
        log(.warning, "已清除该网络配置保存在钥匙串中的密码")
        objectWillChange.send()
        onStateChange?()
    }

    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Keys.profiles)
        }
        defaults.set(selectedProfileID.uuidString, forKey: Keys.selectedProfileID)
    }

    func setLaunchAtLogin(_ enabled: Bool) -> String? {
        do {
            try LaunchAgentManager.shared.setEnabled(enabled)
            launchAtLogin = LaunchAgentManager.shared.isEnabled
            log(.info, enabled ? "已开启开机自动启动" : "已关闭开机自动启动")
            return nil
        } catch {
            launchAtLogin = LaunchAgentManager.shared.isEnabled
            log(.error, "设置开机自启失败：\(error.localizedDescription)")
            return error.localizedDescription
        }
    }

    // MARK: - Smart Profile Resolution

    private func candidateProfiles(preferSelectedOnly: Bool) -> [NetworkProfile] {
        if preferSelectedOnly {
            return [activeProfile]
        }

        let enabledProfiles = profiles.filter { $0.enabled }
        guard !enabledProfiles.isEmpty else { return [activeProfile] }

        var ordered: [NetworkProfile] = []

        // 1. Exact Wi-Fi SSID match comes first
        if let ssid = currentSSID, !ssid.isEmpty {
            let ssidMatches = enabledProfiles.filter {
                !$0.ssid.isEmpty && $0.ssid.caseInsensitiveCompare(ssid) == .orderedSame
            }
            ordered.append(contentsOf: ssidMatches)
        }

        // 2. Active selected profile (if compatible with current SSID or wildcard)
        if let active = enabledProfiles.first(where: { $0.id == selectedProfileID }),
           !ordered.contains(where: { $0.id == active.id }),
           (active.ssid.isEmpty || active.ssid.caseInsensitiveCompare(currentSSID ?? "") == .orderedSame) {
            ordered.append(active)
        }

        // 3. Any other wildcard enabled profiles (auto-probe different portal URLs!)
        for p in enabledProfiles where p.ssid.isEmpty {
            if !ordered.contains(where: { $0.id == p.id }) {
                ordered.append(p)
            }
        }

        return ordered.isEmpty ? [activeProfile] : ordered
    }

    // MARK: - Core Actions

    func checkOnly(trigger: String = "手动检测") async {
        await checkAndAutoLogin(trigger: trigger, allowAutoLogin: false)
    }

    func manualLogin() async {
        pausedAfterManualLogout = false
        pausedForCredentialError = false
        await checkAndAutoLogin(trigger: "手动登录", allowAutoLogin: true, forceLoginAttempt: true)
    }

    func manualLogout(unbindMac: Bool = true) async {
        guard !isBusy else { return }
        isBusy = true
        onStateChange?()
        defer {
            isBusy = false
            onStateChange?()
        }

        let profile = activeProfile
        log(.info, "[\(profile.name)] 正在注销...")

        do {
            let current = try? await client.checkStatus(profile: profile)
            let account = (current?.uid.isEmpty == false ? current!.uid : profile.username)
            let outcome = try await client.logout(profile: profile, account: account, status: current, unbindMac: unbindMac)
            if outcome.success {
                pausedAfterManualLogout = true
                lastMessage = "\(outcome.message)（已暂停自动重连，点击登录可恢复）"
                log(.success, "[\(profile.name)] \(lastMessage)")
            } else {
                lastMessage = outcome.message
                log(.warning, "[\(profile.name)] \(outcome.message)")
            }

            try? await Task.sleep(nanoseconds: 1_200_000_000)
            let after = try await client.checkStatus(profile: profile)
            portalStatus = after
            lastCheckTime = Date()
            state = after.isOnline ? .online : .loginRequired
        } catch {
            lastMessage = error.localizedDescription
            log(.error, "[\(profile.name)] 注销失败：\(error.localizedDescription)")
        }
    }

    func reconnect() async {
        guard !isBusy else { return }
        pausedAfterManualLogout = false
        pausedForCredentialError = false

        log(.info, "[\(activeProfile.name)] 开始执行一键重连（先注销再登录）...")
        await manualLogout(unbindMac: true)
        pausedAfterManualLogout = false
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        await checkAndAutoLogin(trigger: "重连登录", allowAutoLogin: true, forceLoginAttempt: true)
    }

    func resumeAutoReconnect() {
        pausedAfterManualLogout = false
        pausedForCredentialError = false
        autoReconnectEnabled = true
        log(.info, "已恢复自动重连")
        Task {
            await checkAndAutoLogin(trigger: "恢复自动重连", allowAutoLogin: true)
        }
    }

    func checkAndAutoLogin(trigger: String, allowAutoLogin: Bool, forceLoginAttempt: Bool = false) async {
        guard !isBusy else { return }
        isBusy = true
        let previousState = state
        if previousState == .unknown { state = .checking }
        currentSSID = PortalClient.currentWiFiSSID()
        onStateChange?()

        defer {
            isBusy = false
            resetNextPollDate()
            onStateChange?()
        }

        let candidates = candidateProfiles(preferSelectedOnly: forceLoginAttempt)
        var matchedProfile: NetworkProfile?
        var matchedStatus: PortalStatus?
        var lastError: Error?

        for candidate in candidates {
            do {
                let st = try await client.checkStatus(profile: candidate)
                matchedProfile = candidate
                matchedStatus = st
                break
            } catch {
                lastError = error
            }
        }

        guard let profile = matchedProfile, let status = matchedStatus else {
            lastCheckTime = Date()
            if let err = lastError {
                if case PortalError.unreachable = err {
                    state = .unreachable
                    internetReachable = await client.probeDirectInternet()
                    lastMessage = "未检测到已配置的认证服务器（可能处于普通 Wi-Fi 环境）"
                    if previousState != .unreachable || trigger != "定时巡检" {
                        log(.info, "[\(trigger)] 未发现可达的认证门户（共尝试 \(candidates.count) 个网络配置）")
                    }
                } else {
                    state = .error(err.localizedDescription)
                    lastMessage = err.localizedDescription
                    log(.error, "[\(trigger)] 检测失败：\(err.localizedDescription)")
                }
            }
            return
        }

        // Auto-switch active profile if another configured network portal answered
        if selectedProfileID != profile.id {
            selectedProfileID = profile.id
            defaults.set(profile.id.uuidString, forKey: Keys.selectedProfileID)
            log(.info, "已自动匹配当前网络配置：「\(profile.name)」(\(profile.displayEndpoint))")
        }

        portalStatus = status
        lastCheckTime = Date()

        if status.isOnline {
            state = .online
            pausedForCredentialError = false
            internetReachable = await client.probeDirectInternet()
            let info = status.uid.isEmpty ? "IP \(status.ip)" : "账号 \(status.uid) · IP \(status.ip)"
            lastMessage = "[\(profile.name)] 已在线（\(info)）"
            if previousState != .online || trigger != "定时巡检" {
                log(.success, "[\(trigger)] [\(profile.name)] 已连接（\(info)）")
            }
            return
        }

        state = .loginRequired
        internetReachable = false
        lastMessage = "[\(profile.name)] 检测到需要登录（IP \(status.ip.isEmpty ? "未知" : status.ip)）"

        let shouldLogin = forceLoginAttempt
            || (allowAutoLogin && autoReconnectEnabled && !pausedAfterManualLogout && !pausedForCredentialError)

        guard shouldLogin else {
            if pausedAfterManualLogout {
                log(.info, "[\(trigger)] 未认证，但因手动注销已暂停自动重连")
            } else if pausedForCredentialError {
                log(.warning, "[\(trigger)] 未认证，因上次账号/密码报错已暂停自动尝试")
            } else if trigger != "定时巡检" {
                log(.info, "[\(trigger)] \(lastMessage)")
            }
            return
        }

        let username = profile.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = KeychainStore.shared.loadPassword(for: profile.id) ?? ""
        if profile.protocolType != .customHTTP && (username.isEmpty || password.isEmpty) {
            lastMessage = "[\(profile.name)] 尚未配置账号或密码，请打开「网络配置」填写"
            log(.warning, "[\(trigger)] \(lastMessage)")
            return
        }

        state = .loggingIn
        onStateChange?()
        log(.info, "[\(trigger)] 正在登录「\(profile.name)」(\(profile.displayEndpoint))...")

        do {
            let outcome = try await client.login(profile: profile, username: username, password: password, status: status)
            if outcome.success {
                pausedAfterManualLogout = false
                pausedForCredentialError = false
                try? await Task.sleep(nanoseconds: 600_000_000)
                if let refreshed = try? await client.checkStatus(profile: profile) {
                    portalStatus = refreshed
                }
                state = .online
                internetReachable = await client.probeDirectInternet()
                lastCheckTime = Date()
                lastMessage = "[\(profile.name)] \(outcome.message)"
                log(.success, "[\(trigger)] \(lastMessage)")
            } else {
                state = .error(outcome.message)
                lastMessage = "[\(profile.name)] \(outcome.message)"
                if outcome.credentialError {
                    pausedForCredentialError = true
                    log(.error, "[\(trigger)] 登录失败（已暂停自动重试以防锁号）：\(outcome.message)")
                } else {
                    log(.error, "[\(trigger)] 登录失败：\(outcome.message)")
                }
            }
        } catch {
            state = .error(error.localizedDescription)
            lastMessage = error.localizedDescription
            log(.error, "[\(trigger)] 登录请求失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Scheduling & Events

    private func restartPollTimer() {
        pollTimer?.invalidate()
        pollTimer = nil
        countdownTimer?.invalidate()
        countdownTimer = nil
        nextPollDate = nil
        nextCheckCountdown = nil

        guard checkIntervalSeconds > 0 else { return }

        let interval = TimeInterval(checkIntervalSeconds)
        resetNextPollDate()

        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.checkAndAutoLogin(trigger: "定时巡检", allowAutoLogin: true)
            }
        }
        pollTimer?.tolerance = min(5.0, interval * 0.1)

        if isWindowVisible {
            startCountdownTimerIfNeeded()
        }
    }

    private func startCountdownTimerIfNeeded() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        guard isWindowVisible, checkIntervalSeconds > 0 else { return }

        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let target = self.nextPollDate else {
                    self?.nextCheckCountdown = nil
                    return
                }
                self.nextCheckCountdown = max(0, Int(ceil(target.timeIntervalSinceNow)))
            }
        }
    }

    private func resetNextPollDate() {
        if checkIntervalSeconds > 0 {
            nextPollDate = Date().addingTimeInterval(TimeInterval(checkIntervalSeconds))
            if isWindowVisible {
                nextCheckCountdown = checkIntervalSeconds
            }
        } else {
            nextPollDate = nil
            nextCheckCountdown = nil
        }
    }

    private func startDailyTimer() {
        dailyTimer?.invalidate()
        dailyTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateDailySchedule()
            }
        }
        dailyTimer?.tolerance = 5.0
    }

    private func evaluateDailySchedule() {
        guard dailyScheduleEnabled else { return }
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: Date())
        guard comps.hour == dailyScheduleHour, comps.minute == dailyScheduleMinute else { return }

        let key = "\(comps.year ?? 0)-\(comps.month ?? 0)-\(comps.day ?? 0)-\(comps.hour ?? 0):\(comps.minute ?? 0)"
        guard key != lastDailyTriggerKey else { return }
        lastDailyTriggerKey = key

        let timeLabel = String(format: "%02d:%02d", dailyScheduleHour, dailyScheduleMinute)
        Task {
            if dailyScheduleForceRelogin {
                log(.info, "触发每日定时任务（\(timeLabel)）：执行重新登录")
                await reconnect()
            } else {
                log(.info, "触发每日定时任务（\(timeLabel)）：检测并自动登录")
                await checkAndAutoLogin(trigger: "每日定时 \(timeLabel)", allowAutoLogin: true)
            }
        }
    }

    private func configureNetworkMonitor() {
        pathMonitor?.cancel()
        pathMonitor = nil
        hasReceivedInitialPath = false

        guard checkOnNetworkChange else { return }

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                if !self.hasReceivedInitialPath {
                    self.hasReceivedInitialPath = true
                    return
                }
                guard path.status == .satisfied else { return }
                self.networkDebounceWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    Task { @MainActor in
                        await self?.checkAndAutoLogin(trigger: "网络变化", allowAutoLogin: true)
                    }
                }
                self.networkDebounceWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
            }
        }
        monitor.start(queue: pathQueue)
        pathMonitor = monitor
    }

    private func configureWakeObserver() {
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.checkOnWake else { return }
                self.log(.info, "检测到系统从休眠唤醒，3 秒后检测校园网...")
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await self.checkAndAutoLogin(trigger: "系统唤醒", allowAutoLogin: true)
            }
        }
    }

    // MARK: - Logging

    func log(_ level: LogEntry.Level, _ message: String) {
        let entry = LogEntry(timestamp: Date(), level: level, message: message)
        logs.insert(entry, at: 0)
        if logs.count > 120 {
            logs.removeLast(logs.count - 120)
        }
        appendToDiskLog(entry)
    }

    func clearLogs() {
        logs.removeAll()
    }

    private func appendToDiskLog(_ entry: LogEntry) {
        let iso = ISO8601DateFormatter().string(from: entry.timestamp)
        let line = "[\(iso)] [\(entry.level.rawValue)] \(entry.message)\n"
        guard let data = line.data(using: .utf8) else { return }

        let dir = logFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        if let attrs = try? FileManager.default.attributesOfItem(atPath: logFileURL.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > 512_000 {
            try? FileManager.default.removeItem(at: logFileURL)
        }

        if FileManager.default.fileExists(atPath: logFileURL.path),
           let handle = try? FileHandle(forWritingTo: logFileURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logFileURL)
        }
    }
}
