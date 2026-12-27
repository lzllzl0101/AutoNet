import AppKit
import SwiftUI

enum AutoNetTheme {
    // Warm vermilion coral matching AutoNet & 一船人 icon family
    static let brand = Color(red: 0.91, green: 0.31, blue: 0.24)
    static let online = Color(red: 0.16, green: 0.68, blue: 0.42)
    static let warning = Color(red: 0.92, green: 0.56, blue: 0.12)
    static let danger = Color(red: 0.88, green: 0.25, blue: 0.25)

    static let cardFill = Color(nsColor: .controlBackgroundColor)
    static let canvasFill = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor.windowBackgroundColor
            : NSColor(srgbRed: 0.968, green: 0.961, blue: 0.951, alpha: 1.0)
    })
    static let subtleFill = Color.primary.opacity(0.045)
    static let hairline = Color.primary.opacity(0.075)
}

enum TopTab: Int, CaseIterable, Identifiable {
    case connect = 0
    case networks = 1
    case settings = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .connect: return "连接"
        case .networks: return "网络"
        case .settings: return "设置"
        }
    }
}

@MainActor
final class DashboardUIState: ObservableObject {
    @Published var tab: TopTab = .connect
    @Published var toastMessage: String? = nil
    @Published var toastIsError: Bool = false
    @Published var pulseActive: Bool = false
    var toastDismissTask: Task<Void, Never>? = nil

    // Home Inline Quick-Login (for first-time / unconfigured active network)
    @Published var quickUsername: String = ""
    @Published var quickPassword: String = ""
    @Published var showQuickPassword: Bool = false
    @Published var isQuickDetecting: Bool = false

    // Add / Edit Network Sheet
    @Published var editingProfile: NetworkProfile = NetworkProfile.blankCustom()
    @Published var isCreatingNewProfile: Bool = false
    @Published var editorPasswordInput: String = ""
    @Published var showEditorPassword: Bool = false
    @Published var showEditorAdvanced: Bool = false
    @Published var isDetectingPortal: Bool = false
    @Published var detectHint: String? = nil
    @Published var showEditorSheet: Bool = false

    // Share-Code Import Sheet
    @Published var showImportSheet: Bool = false
    @Published var importTextInput: String = ""
    @Published var importError: String? = nil

    // Logs Sheet (tucked neatly under Settings)
    @Published var showLogsSheet: Bool = false

    // Schedule Custom Interval
    @Published var customIntervalValue: String = ""
    @Published var customIntervalUnit: DashboardView.IntervalUnit = .minutes
}

struct CleanCard<Content: View>: View {
    let padding: CGFloat
    let tint: Color?
    @ViewBuilder let content: () -> Content

    init(padding: CGFloat = 16, tint: Color? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.tint = tint
        self.content = content
    }

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(AutoNetTheme.cardFill)
                    if let tint {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [tint.opacity(0.09), tint.opacity(0.01)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(tint?.opacity(0.18) ?? AutoNetTheme.hairline, lineWidth: 1)
            )
    }
}

struct DashboardView: View {
    @ObservedObject var service: MonitorService
    @ObservedObject var ui: DashboardUIState

    enum IntervalUnit: String, CaseIterable, Identifiable {
        case seconds = "秒"
        case minutes = "分钟"
        var id: String { rawValue }
    }

    private let intervalPresets: [(label: String, seconds: Int)] = [
        ("不定时查", 0),
        ("30 秒", 30),
        ("1 分钟", 60),
        ("3 分钟", 180),
        ("5 分钟", 300),
        ("10 分钟", 600),
        ("30 分钟", 1800)
    ]

    var body: some View {
        VStack(spacing: 0) {
            topNavBar

            if let msg = ui.toastMessage {
                toastBanner(message: msg, isError: ui.toastIsError)
            }

            Group {
                switch ui.tab {
                case .connect:
                    connectHomePage
                case .networks:
                    networksPage
                case .settings:
                    settingsPage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 440, height: 590)
        .background(AutoNetTheme.canvasFill)
        .animation(.easeInOut(duration: 0.2), value: ui.toastMessage)
        .onAppear {
            syncQuickInputs()
            syncCustomIntervalFields()
            ui.pulseActive = service.isBusy
        }
        .onChange(of: service.isBusy) { busy in
            ui.pulseActive = busy
        }
        .onChange(of: service.selectedProfileID) { _ in
            syncQuickInputs()
        }
        .sheet(isPresented: $ui.showEditorSheet) {
            SimpleNetworkEditorSheet(service: service, ui: ui)
        }
        .sheet(isPresented: $ui.showImportSheet) {
            ImportShareSheet(service: service, ui: ui)
        }
        .sheet(isPresented: $ui.showLogsSheet) {
            LogsSheet(service: service, ui: ui)
        }
    }

    // MARK: - Minimal Top Bar

    private var topNavBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 24, height: 24)
                }
                Text("AutoNet")
                    .font(.system(size: 14, weight: .bold))
            }

            Spacer()

            // Calm 3-pill navigation
            HStack(spacing: 2) {
                ForEach(TopTab.allCases) { item in
                    let active = ui.tab == item
                    Button {
                        ui.tab = item
                    } label: {
                        Text(item.title)
                            .font(.system(size: 12, weight: active ? .semibold : .regular))
                            .foregroundColor(active ? AutoNetTheme.brand : .secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(
                                Capsule()
                                    .fill(active ? AutoNetTheme.brand.opacity(0.13) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(AutoNetTheme.subtleFill)
            .clipShape(Capsule())
        }
        .padding(.horizontal, 18)
        .padding(.top, 34) // Clears macOS traffic light buttons cleanly
        .padding(.bottom, 12)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(Divider(), alignment: .bottom)
    }

    private func toastBanner(message: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundColor(isError ? AutoNetTheme.danger : AutoNetTheme.online)
                .font(.system(size: 13))
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
            Spacer()
            Button { ui.toastMessage = nil } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background((isError ? AutoNetTheme.danger : AutoNetTheme.online).opacity(0.11))
    }

    // MARK: - Tab 0: Effortless Connect Home

    private var connectHomePage: some View {
        let active = service.activeProfile
        let hasCreds = service.hasCredentials(for: active)
        let needsQuickSetup = (active.protocolType != .customHTTP && !hasCreds) || service.pausedForCredentialError

        return ScrollView {
            VStack(spacing: 14) {
                // Hero Status & Primary Action Card
                CleanCard(padding: 20, tint: statusColor) {
                    VStack(spacing: 16) {
                        // Top Row: Active network selector pill + subtle refresh button
                        HStack {
                            if service.profiles.count > 1 {
                                Menu {
                                    ForEach(service.profiles) { p in
                                        Button {
                                            service.selectProfile(p.id)
                                            Task { await service.checkOnly(trigger: "切换网络") }
                                        } label: {
                                            Text(p.id == active.id ? "✓ \(p.name)" : p.name)
                                        }
                                    }
                                    Divider()
                                    Button("管理我的网络...") { ui.tab = .networks }
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle().fill(statusColor).frame(width: 7, height: 7)
                                        Text(active.name)
                                            .font(.system(size: 12, weight: .medium))
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 9, weight: .semibold))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Color(nsColor: .windowBackgroundColor).opacity(0.75))
                                    .clipShape(Capsule())
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                            } else {
                                HStack(spacing: 6) {
                                    Circle().fill(statusColor).frame(width: 7, height: 7)
                                    Text(active.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color(nsColor: .windowBackgroundColor).opacity(0.65))
                                .clipShape(Capsule())
                            }

                            Spacer()

                            Button {
                                Task { await service.checkOnly(trigger: "手动检查") }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(service.isBusy)
                            .help("重新检查当前网络状态")
                        }

                        // Centerpiece Calm Status Orb & Headline
                        VStack(spacing: 10) {
                            ZStack {
                                Circle()
                                    .fill(statusColor.opacity(0.14))
                                    .frame(width: 68, height: 68)
                                    .scaleEffect(ui.pulseActive ? 1.14 : 1.0)
                                    .opacity(ui.pulseActive ? 0.55 : 1.0)
                                    .animation(
                                        ui.pulseActive
                                            ? .easeInOut(duration: 0.95).repeatForever(autoreverses: true)
                                            : .easeOut(duration: 0.25),
                                        value: ui.pulseActive
                                    )
                                Circle()
                                    .fill(statusColor.opacity(0.22))
                                    .frame(width: 50, height: 50)
                                if service.isBusy {
                                    ProgressView()
                                        .scaleEffect(0.85)
                                } else {
                                    Image(systemName: statusSymbol)
                                        .font(.system(size: 24, weight: .semibold))
                                        .foregroundColor(statusColor)
                                }
                            }

                            Text(friendlyHeadline)
                                .font(.system(size: 20, weight: .bold))
                                .multilineTextAlignment(.center)

                            Text(friendlySubtitle)
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 2)

                        // Inline Quick Account Setup (Zero modal, zero jargon!)
                        if needsQuickSetup {
                            VStack(spacing: 10) {
                                if service.pausedForCredentialError {
                                    Text("刚才提示账号或密码有误，请重新核对：")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundColor(AutoNetTheme.danger)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }

                                TextField("输入校园卡号 / 账号", text: $ui.quickUsername)
                                    .textFieldStyle(.roundedBorder)

                                HStack(spacing: 6) {
                                    if ui.showQuickPassword {
                                        TextField("输入登录密码", text: $ui.quickPassword)
                                            .textFieldStyle(.roundedBorder)
                                            .onSubmit { quickSaveAndConnect() }
                                    } else {
                                        SecureField("输入登录密码", text: $ui.quickPassword)
                                            .textFieldStyle(.roundedBorder)
                                            .onSubmit { quickSaveAndConnect() }
                                    }
                                    Button {
                                        ui.showQuickPassword.toggle()
                                    } label: {
                                        Image(systemName: ui.showQuickPassword ? "eye.slash" : "eye")
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                }

                                Button {
                                    quickSaveAndConnect()
                                } label: {
                                    Text(service.state == .online ? "保存密码，下次断网自动连" : "保存并立即连接")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 5)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(AutoNetTheme.brand)
                                .disabled(service.isBusy)

                                HStack {
                                    Text("密码加密存在本机系统钥匙串中")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Button("改网址 / 换学校") {
                                        openEditor(for: active, isNew: false)
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(AutoNetTheme.brand)
                                }
                            }
                            .padding(.top, 4)
                        } else {
                            // Clean Primary Action Row
                            if service.state == .online {
                                HStack(spacing: 10) {
                                    Button {
                                        Task { await service.reconnect() }
                                    } label: {
                                        Label("重新连接", systemImage: "arrow.triangle.2.circlepath")
                                            .font(.system(size: 13, weight: .medium))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 4)
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(service.isBusy)

                                    Button(role: .destructive) {
                                        Task { await service.manualLogout(unbindMac: true) }
                                    } label: {
                                        Label("断开连接", systemImage: "power")
                                            .font(.system(size: 13, weight: .medium))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 4)
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(service.isBusy)
                                }
                            } else {
                                Button {
                                    Task { await service.manualLogin() }
                                } label: {
                                    Label(service.isBusy ? "正在连接..." : "一键连接网络", systemImage: "bolt.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(AutoNetTheme.brand)
                                .disabled(service.isBusy)

                                if service.pausedAfterManualLogout {
                                    Text("你刚才手动断开了网络，点击上方按钮连接后会自动恢复断线重连。")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                        .multilineTextAlignment(.center)
                                }
                            }
                        }
                    }
                }

                // Calm Auto-Reconnect Card (Plain Human Language!)
                CleanCard(padding: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("自动保持在线")
                                    .font(.system(size: 14, weight: .semibold))
                                Text("断网、切回校园网或打开电脑盖时自动帮你连上")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $service.autoReconnectEnabled)
                                .labelsHidden()
                                .toggleStyle(.switch)
                        }

                        if service.autoReconnectEnabled {
                            Divider()
                            HStack(spacing: 6) {
                                Text("检查频率")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                Spacer()
                                ForEach([(60, "1分钟"), (180, "3分钟"), (300, "5分钟")], id: \.0) { sec, label in
                                    let active = service.checkIntervalSeconds == sec
                                    Button(label) {
                                        service.checkIntervalSeconds = sec
                                        syncCustomIntervalFields()
                                        showToast("已设为每 \(label) 自动检查一次", isError: false)
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(active ? AutoNetTheme.brand.opacity(0.14) : AutoNetTheme.subtleFill)
                                    .foregroundColor(active ? AutoNetTheme.brand : .primary)
                                    .clipShape(Capsule())
                                }
                                Button("更多 ›") { ui.tab = .settings }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(AutoNetTheme.brand)
                            }
                        }
                    }
                }

                // Subtle Bottom Connection Summary (only when online, quiet & clean)
                if let st = service.portalStatus, st.isOnline {
                    HStack(spacing: 12) {
                        if !st.uid.isEmpty {
                            Label(st.name.isEmpty ? st.uid : "\(st.name) · \(st.uid)", systemImage: "person")
                        }
                        if st.usedFlowKB > 0 {
                            Label("已用 \(st.formattedFlow)", systemImage: "arrow.up.arrow.down")
                        }
                        Spacer()
                        if !st.ip.isEmpty {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(st.ip, forType: .string)
                                showToast("已复制本机 IP：\(st.ip)", isError: false)
                            } label: {
                                HStack(spacing: 3) {
                                    Text(st.ip)
                                        .font(.system(size: 11, design: .monospaced))
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 9))
                                }
                            }
                            .buttonStyle(.plain)
                            .help("点击复制本机 IP")
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6)
                }
            }
            .padding(16)
        }
    }

    // MARK: - Tab 1: My Networks (Zero-Jargon Multi-Network)

    private var networksPage: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("我的网络")
                        .font(.system(size: 15, weight: .bold))
                    Text("不同地方的校园网各存一个，切换 Wi-Fi 自动匹配")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()

                Menu {
                    ForEach(NetworkProfile.builtInPresets) { preset in
                        Button(preset.title) {
                            openEditor(for: preset.makeProfile(), isNew: true)
                        }
                    }
                    Divider()
                    Button("粘贴好友分享码导入...") {
                        ui.importTextInput = ""
                        ui.importError = nil
                        ui.showImportSheet = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 15))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("选择常见学校或导入好友分享")

                Button {
                    openEditor(for: NetworkProfile.blankCustom(), isNew: true)
                } label: {
                    Label("添加", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(AutoNetTheme.brand)
                .controlSize(.small)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(service.profiles) { profile in
                        simpleProfileCard(profile)
                    }
                }
                .padding(16)
            }
        }
    }

    private func simpleProfileCard(_ profile: NetworkProfile) -> some View {
        let isSelected = profile.id == service.selectedProfileID
        let hasPwd = service.hasCredentials(for: profile)

        return CleanCard(padding: 14, tint: isSelected ? AutoNetTheme.brand : nil) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "wifi")
                        .foregroundColor(isSelected ? AutoNetTheme.brand : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.name)
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(profile.portalURL.isEmpty ? "未填写网址" : profile.portalURL)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { profile.enabled },
                        set: { service.toggleProfileEnabled(profile.id, enabled: $0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                HStack(spacing: 8) {
                    Label(
                        hasPwd ? "已存账号 \(profile.username)" : "未填账号密码",
                        systemImage: hasPwd ? "lock.fill" : "key"
                    )
                    .font(.system(size: 11))
                    .foregroundColor(hasPwd ? AutoNetTheme.online : AutoNetTheme.warning)

                    Spacer()

                    if !isSelected {
                        Button("使用此网络") {
                            service.selectProfile(profile.id)
                            ui.tab = .connect
                            Task { await service.checkOnly(trigger: "切换网络") }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button {
                        if let code = profile.exportShareCode() {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(code, forType: .string)
                            showToast("已复制分享码（不含你的账号密码），发给同学粘贴导入即可", isError: false)
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("分享给同学（不含账号密码）")

                    Button("编辑") {
                        openEditor(for: profile, isNew: false)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if service.profiles.count > 1 {
                        Button(role: .destructive) {
                            service.deleteProfile(profile.id)
                            showToast("已删除「\(profile.name)」", isError: false)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: Clean Settings

    private var settingsPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                CleanCard(padding: 15) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("多久自动检查一次网络？")
                            .font(.system(size: 13.5, weight: .semibold))

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6)], spacing: 6) {
                            ForEach(intervalPresets, id: \.seconds) { preset in
                                let active = service.checkIntervalSeconds == preset.seconds
                                Button(preset.label) {
                                    service.checkIntervalSeconds = preset.seconds
                                    syncCustomIntervalFields()
                                    showToast("检查间隔已设为：\(intervalDescription(preset.seconds))", isError: false)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(active ? AutoNetTheme.brand : nil)
                            }
                        }

                        HStack(spacing: 6) {
                            Text("自定义")
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                            TextField("数字", text: $ui.customIntervalValue)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 62)
                            Picker("", selection: $ui.customIntervalUnit) {
                                ForEach(IntervalUnit.allCases) { u in
                                    Text(u.rawValue).tag(u)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 72)
                            Button("应用") { applyCustomInterval() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            Spacer()
                        }
                    }
                }

                CleanCard(padding: 15) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("自动连接时机")
                            .font(.system(size: 13.5, weight: .semibold))

                        plainToggleRow("切换 Wi-Fi 时自动连", subtitle: "刚连上校园网时自动帮你登录", isOn: $service.checkOnNetworkChange)
                        Divider()
                        plainToggleRow("打开电脑盖唤醒时自动连", subtitle: "合盖休眠再打开后马上恢复网络", isOn: $service.checkOnWake)
                        Divider()

                        VStack(alignment: .leading, spacing: 8) {
                            plainToggleRow("每天固定时间自动连", subtitle: "适合凌晨会自动断网的宿舍区", isOn: $service.dailyScheduleEnabled)
                            if service.dailyScheduleEnabled {
                                HStack(spacing: 10) {
                                    DatePicker("", selection: dailyTimeBinding, displayedComponents: .hourAndMinute)
                                        .labelsHidden()
                                        .datePickerStyle(.stepperField)
                                    Toggle("先断开再重连", isOn: $service.dailyScheduleForceRelogin)
                                        .font(.system(size: 11.5))
                                }
                            }
                        }

                        Divider()

                        plainToggleRow(
                            "开机自动启动",
                            subtitle: "静默留在顶部菜单栏，关掉窗口也不占内存",
                            isOn: Binding(
                                get: { service.launchAtLogin },
                                set: { newVal in
                                    if let err = service.setLaunchAtLogin(newVal) {
                                        showToast(err, isError: true)
                                    } else {
                                        showToast(newVal ? "已开启开机自动启动" : "已关闭开机自动启动", isError: false)
                                    }
                                }
                            )
                        )
                    }
                }

                CleanCard(padding: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("连接记录")
                                .font(.system(size: 13, weight: .semibold))
                            Text("仅在排查连不上网时查看，密码永不记录")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("查看记录 (\(service.logs.count))") {
                            ui.showLogsSheet = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                HStack {
                    Spacer()
                    Text("AutoNet v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0") · 密码仅存本机系统钥匙串，零广告零上传")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary.opacity(0.8))
                    Spacer()
                }
                .padding(.top, 2)
            }
            .padding(16)
        }
    }

    private func plainToggleRow(_ title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    // MARK: - Helpers & Friendly Copy

    private var friendlyHeadline: String {
        switch service.state {
        case .online: return "已连上网络"
        case .loginRequired: return "尚未登录校园网"
        case .loggingIn: return "正在帮你连接..."
        case .checking, .unknown: return "正在检查网络..."
        case .unreachable: return "当前不是校园网"
        case .error: return "没能连上网络"
        }
    }

    private var friendlySubtitle: String {
        switch service.state {
        case .online:
            if let cd = service.nextCheckCountdown, service.autoReconnectEnabled, service.checkIntervalSeconds > 0 {
                return "网络正常，\(cd) 秒后自动再检查一次"
            }
            return service.autoReconnectEnabled ? "网络正常，AutoNet 正在后台帮你守着" : "网络正常"
        case .loginRequired:
            return service.hasCredentials(for: service.activeProfile)
                ? "点一下按钮，马上帮你自动登录"
                : "填一次账号密码，以后断网自动帮你连"
        case .loggingIn:
            return "正在自动完成登录，稍等一秒就好"
        case .checking, .unknown:
            return "马上确认当前网络是否需要登录"
        case .unreachable:
            return service.internetReachable == true
                ? "当前处于普通 Wi-Fi，已可以直接上网"
                : "还没连上校园网 Wi-Fi 或网线"
        case .error(let msg):
            return msg
        }
    }

    private var statusColor: Color {
        switch service.state {
        case .online: return AutoNetTheme.online
        case .loginRequired: return AutoNetTheme.warning
        case .unreachable: return .secondary
        case .checking, .loggingIn: return AutoNetTheme.brand
        case .error: return AutoNetTheme.danger
        case .unknown: return .secondary
        }
    }

    private var statusSymbol: String {
        switch service.state {
        case .online: return "checkmark"
        case .loginRequired: return "wifi.exclamationmark"
        case .unreachable: return "wifi"
        case .checking, .loggingIn: return "arrow.triangle.2.circlepath"
        case .error: return "exclamationmark"
        case .unknown: return "wifi"
        }
    }

    private func syncQuickInputs() {
        ui.quickUsername = service.activeProfile.username
        ui.quickPassword = ""
    }

    private func quickSaveAndConnect() {
        let user = ui.quickUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty else {
            showToast("请先输入你的账号", isError: true)
            return
        }
        let pwd = ui.quickPassword
        let hasExisting = KeychainStore.shared.hasPassword(for: service.activeProfile.id)
        guard !pwd.isEmpty || hasExisting else {
            showToast("请先输入你的密码", isError: true)
            return
        }

        var updated = service.activeProfile
        updated.username = user
        if let err = service.upsertProfile(updated, newPassword: pwd.isEmpty ? nil : pwd) {
            showToast(err, isError: true)
            return
        }
        ui.quickPassword = ""
        if service.state == .online {
            showToast("已保存账号密码，下次断网或开盖会自动帮你连上", isError: false)
        } else {
            Task { await service.manualLogin() }
        }
    }

    private func openEditor(for profile: NetworkProfile, isNew: Bool) {
        ui.editingProfile = profile
        ui.isCreatingNewProfile = isNew
        ui.editorPasswordInput = ""
        ui.showEditorPassword = false
        ui.showEditorAdvanced = false
        ui.detectHint = nil
        ui.showEditorSheet = true
    }

    private var dailyTimeBinding: Binding<Date> {
        Binding<Date>(
            get: {
                var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
                comps.hour = service.dailyScheduleHour
                comps.minute = service.dailyScheduleMinute
                return Calendar.current.date(from: comps) ?? Date()
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                service.dailyScheduleHour = comps.hour ?? 5
                service.dailyScheduleMinute = comps.minute ?? 0
            }
        )
    }

    private func syncCustomIntervalFields() {
        if service.checkIntervalSeconds == 0 {
            ui.customIntervalValue = ""
        } else if service.checkIntervalSeconds % 60 == 0 {
            ui.customIntervalUnit = .minutes
            ui.customIntervalValue = "\(service.checkIntervalSeconds / 60)"
        } else {
            ui.customIntervalUnit = .seconds
            ui.customIntervalValue = "\(service.checkIntervalSeconds)"
        }
    }

    private func applyCustomInterval() {
        let trimmed = ui.customIntervalValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let num = Int(trimmed), num >= 0 else {
            showToast("请输入正整数（填 0 表示关闭定时检查）", isError: true)
            return
        }
        let seconds = ui.customIntervalUnit == .minutes ? num * 60 : num
        if seconds > 0 && seconds < 5 {
            showToast("最短间隔为 5 秒", isError: true)
            return
        }
        service.checkIntervalSeconds = seconds
        showToast("检查间隔已更新为：\(intervalDescription(seconds))", isError: false)
    }

    private func showToast(_ msg: String, isError: Bool) {
        ui.toastDismissTask?.cancel()
        ui.toastMessage = msg
        ui.toastIsError = isError
        let delayNs: UInt64 = isError ? 5_000_000_000 : 2_800_000_000
        ui.toastDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delayNs)
            if !Task.isCancelled && ui.toastMessage == msg {
                ui.toastMessage = nil
            }
        }
    }

    private func intervalDescription(_ sec: Int) -> String {
        if sec <= 0 { return "不定时检查（仅切网/唤醒时）" }
        if sec % 3600 == 0 { return "每 \(sec / 3600) 小时" }
        if sec % 60 == 0 { return "每 \(sec / 60) 分钟" }
        return "每 \(sec) 秒"
    }
}

// MARK: - Simple Zero-Jargon Network Editor Sheet

struct SimpleNetworkEditorSheet: View {
    @ObservedObject var service: MonitorService
    @ObservedObject var ui: DashboardUIState

    var body: some View {
        let hasStoredPwd = KeychainStore.shared.hasPassword(for: ui.editingProfile.id)

        VStack(spacing: 0) {
            HStack {
                Text(ui.isCreatingNewProfile ? "添加校园网" : "编辑网络")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                Button("取消") { ui.showEditorSheet = false }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let hint = ui.detectHint {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles")
                                .foregroundColor(AutoNetTheme.brand)
                            Text(hint)
                                .font(.system(size: 11.5))
                            Spacer()
                        }
                        .padding(10)
                        .background(AutoNetTheme.brand.opacity(0.09))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    // Only 4 plain-language fields! No jargon!
                    VStack(alignment: .leading, spacing: 12) {
                        labeledField("给它起个名字") {
                            TextField("比如：宿舍网 / 教学楼 / 实验室", text: $ui.editingProfile.name)
                                .textFieldStyle(.roundedBorder)
                        }

                        labeledField("登录页网址（粘浏览器地址栏里的，或点自动找）") {
                            HStack(spacing: 6) {
                                TextField("比如：172.30.255.42", text: $ui.editingProfile.portalURL)
                                    .textFieldStyle(.roundedBorder)
                                Button {
                                    detectPortal()
                                } label: {
                                    if ui.isDetectingPortal {
                                        ProgressView().scaleEffect(0.55)
                                    } else {
                                        Label("自动识别", systemImage: "wand.and.stars")
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(ui.isDetectingPortal)
                            }
                        }

                        labeledField("账号") {
                            TextField("你的学号 / 校园卡号", text: $ui.editingProfile.username)
                                .textFieldStyle(.roundedBorder)
                        }

                        labeledField("密码（加密存在系统钥匙串）") {
                            HStack(spacing: 6) {
                                if ui.showEditorPassword {
                                    TextField(hasStoredPwd ? "留空则保留原密码" : "输入密码", text: $ui.editorPasswordInput)
                                        .textFieldStyle(.roundedBorder)
                                        .onSubmit { save(andConnect: true) }
                                } else {
                                    SecureField(hasStoredPwd ? "已保存（留空保留原密码）" : "输入密码", text: $ui.editorPasswordInput)
                                        .textFieldStyle(.roundedBorder)
                                        .onSubmit { save(andConnect: true) }
                                }
                                Button {
                                    ui.showEditorPassword.toggle()
                                } label: {
                                    Image(systemName: ui.showEditorPassword ? "eye.slash" : "eye")
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }

                    // Everything technical tucked quietly out of sight
                    DisclosureGroup("高级选项（连不上时再改，平时不用管）", isExpanded: $ui.showEditorAdvanced) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("认证方式")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                    .frame(width: 72, alignment: .trailing)
                                Picker("", selection: $ui.editingProfile.protocolType) {
                                    ForEach(PortalProtocol.allCases) { p in
                                        Text(p.displayName).tag(p)
                                    }
                                }
                                .labelsHidden()
                            }

                            HStack {
                                Text("指定 Wi-Fi")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                    .frame(width: 72, alignment: .trailing)
                                TextField("留空自动匹配", text: $ui.editingProfile.ssid)
                                    .textFieldStyle(.roundedBorder)
                                Button("当前") {
                                    if let ssid = PortalClient.currentWiFiSSID() {
                                        ui.editingProfile.ssid = ssid
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }

                            HStack {
                                Text("运营商后缀")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                    .frame(width: 72, alignment: .trailing)
                                TextField("可选，如 @cmcc / @unicom", text: $ui.editingProfile.accountSuffix)
                                    .textFieldStyle(.roundedBorder)
                            }

                            if ui.editingProfile.protocolType == .drcomEportal || ui.editingProfile.protocolType == .auto {
                                HStack {
                                    Text("端口 / 前缀")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                        .frame(width: 72, alignment: .trailing)
                                    TextField("801", value: $ui.editingProfile.eportalPort, format: .number)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 64)
                                    TextField(",0,", text: $ui.editingProfile.accountPrefix)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 60)
                                }
                            } else if ui.editingProfile.protocolType == .srun {
                                HStack {
                                    Text("ac_id")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                        .frame(width: 72, alignment: .trailing)
                                    TextField("1", text: $ui.editingProfile.srunAcId)
                                        .textFieldStyle(.roundedBorder)
                                }
                            } else if ui.editingProfile.protocolType == .ruijie {
                                HStack {
                                    Text("Service")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                        .frame(width: 72, alignment: .trailing)
                                    TextField("可选", text: $ui.editingProfile.ruijieService)
                                        .textFieldStyle(.roundedBorder)
                                }
                            } else if ui.editingProfile.protocolType == .customHTTP {
                                HStack {
                                    Text("请求方式")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                        .frame(width: 72, alignment: .trailing)
                                    Picker("", selection: $ui.editingProfile.customMethod) {
                                        ForEach(CustomHTTPMethod.allCases) { m in
                                            Text(m.displayName).tag(m)
                                        }
                                    }
                                    .labelsHidden()
                                }
                                if ui.editingProfile.customMethod != .get {
                                    HStack {
                                        Text("请求体")
                                            .font(.system(size: 11.5))
                                            .foregroundColor(.secondary)
                                            .frame(width: 72, alignment: .trailing)
                                        TextField("user={username}&pass={password}", text: $ui.editingProfile.customBodyTemplate)
                                            .textFieldStyle(.roundedBorder)
                                    }
                                }
                                HStack {
                                    Text("注销网址")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                        .frame(width: 72, alignment: .trailing)
                                    TextField("可选", text: $ui.editingProfile.customLogoutURL)
                                        .textFieldStyle(.roundedBorder)
                                }
                            }

                            if hasStoredPwd {
                                HStack {
                                    Spacer()
                                    Button("清除已存密码", role: .destructive) {
                                        service.clearPassword(for: ui.editingProfile.id)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                        .padding(.top, 8)
                    }
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                }
                .padding(16)
            }

            Divider()

            HStack {
                Spacer()
                Button("仅保存") { save(andConnect: false) }
                    .buttonStyle(.bordered)
                Button("保存并连接") { save(andConnect: true) }
                    .buttonStyle(.borderedProminent)
                    .tint(AutoNetTheme.brand)
            }
            .padding(14)
        }
        .frame(width: 420, height: 470)
    }

    private func labeledField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.secondary)
            content()
        }
    }

    private func detectPortal() {
        ui.isDetectingPortal = true
        ui.detectHint = nil
        Task {
            let detected = await PortalClient.shared.detectCurrentPortal()
            ui.isDetectingPortal = false
            if let d = detected {
                ui.editingProfile.portalURL = d.portalURL
                ui.editingProfile.protocolType = d.protocolType
                ui.editingProfile.eportalPort = d.eportalPort
                ui.editingProfile.srunAcId = d.srunAcId
                if let ssid = PortalClient.currentWiFiSSID(), ui.editingProfile.ssid.isEmpty {
                    ui.editingProfile.ssid = ssid
                }
                ui.detectHint = "已自动找到当前网络的登录地址（\(d.portalURL)），填好账号密码点保存就行！"
            } else {
                ui.detectHint = "当前没检测到校园网登录页，你可以直接把平时浏览器里的网址复制进来。"
            }
        }
    }

    private func save(andConnect: Bool) {
        let pwdArg = ui.editorPasswordInput.isEmpty ? nil : ui.editorPasswordInput
        if let err = service.upsertProfile(ui.editingProfile, newPassword: pwdArg) {
            ui.toastMessage = err
            ui.toastIsError = true
            return
        }
        ui.editorPasswordInput = ""
        ui.showEditorSheet = false
        ui.toastMessage = "已保存「\(ui.editingProfile.name)」"
        ui.toastIsError = false
        if andConnect {
            ui.tab = .connect
            Task { await service.manualLogin() }
        }
    }
}

// MARK: - Share-Code Import Sheet

struct ImportShareSheet: View {
    @ObservedObject var service: MonitorService
    @ObservedObject var ui: DashboardUIState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("导入同学分享的网络")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                Button("粘贴") {
                    if let str = NSPasteboard.general.string(forType: .string) {
                        ui.importTextInput = str
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Text("粘贴分享码即可自动填好学校网址，导入后只需输入你自己的账号密码。")
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)

            TextEditor(text: $ui.importTextInput)
                .font(.system(size: 11.5, design: .monospaced))
                .frame(height: 90)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AutoNetTheme.hairline))

            if let err = ui.importError {
                Text(err).font(.system(size: 11.5)).foregroundColor(AutoNetTheme.danger)
            }

            HStack {
                Spacer()
                Button("取消") { ui.showImportSheet = false }.buttonStyle(.bordered)
                Button("下一步") {
                    if let imported = NetworkProfile.importFromShareCode(ui.importTextInput) {
                        ui.showImportSheet = false
                        ui.editingProfile = imported
                        ui.isCreatingNewProfile = true
                        ui.editorPasswordInput = ""
                        ui.showEditorAdvanced = false
                        ui.detectHint = "已导入「\(imported.name)」，填上你的账号密码就能连啦！"
                        ui.showEditorSheet = true
                    } else {
                        ui.importError = "分享码格式不太对，请重新完整复制。"
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(AutoNetTheme.brand)
            }
        }
        .padding(18)
        .frame(width: 400)
    }
}

// MARK: - Quiet Logs Sheet

struct LogsSheet: View {
    @ObservedObject var service: MonitorService
    @ObservedObject var ui: DashboardUIState

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("最近连接记录")
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                Button("复制") {
                    let all = service.logs.map { "[\($0.timeString)] \($0.message)" }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(all, forType: .string)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("清空") { service.clearLogs() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("完成") { ui.showLogsSheet = false }
                    .buttonStyle(.borderedProminent)
                    .tint(AutoNetTheme.brand)
                    .controlSize(.small)
            }
            .padding(14)

            Divider()

            if service.logs.isEmpty {
                Spacer()
                Text("还没有记录")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Spacer()
            } else {
                List(service.logs) { entry in
                    HStack(alignment: .top, spacing: 8) {
                        Text(entry.timeString)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                        Text(entry.message)
                            .font(.system(size: 11.5))
                            .textSelection(.enabled)
                    }
                }
                .listStyle(.inset)
            }
        }
        .frame(width: 460, height: 380)
    }
}
