import Foundation

enum PortalProtocol: String, Codable, CaseIterable, Identifiable {
    case auto = "auto"
    case drcomEportal = "drcom_eportal"
    case srun = "srun"
    case ruijie = "ruijie"
    case drcomLegacyPost = "drcom_legacy_post"
    case customHTTP = "custom_http"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "自动识别（推荐）"
        case .drcomEportal: return "Dr.COM ePortal"
        case .srun: return "深澜 Srun"
        case .ruijie: return "锐捷 ePortal"
        case .drcomLegacyPost: return "Dr.COM 经典表单"
        case .customHTTP: return "自定义网址请求"
        }
    }

    var shortBadge: String {
        switch self {
        case .auto: return "自动识别"
        case .drcomEportal: return "校园网"
        case .srun: return "校园网"
        case .ruijie: return "校园网"
        case .drcomLegacyPost: return "校园网"
        case .customHTTP: return "自定义"
        }
    }

    var hintURL: String {
        switch self {
        case .auto: return "把浏览器里的登录网址粘到这里，例如 172.30.255.42"
        case .drcomEportal: return "例如：http://172.30.255.42"
        case .srun: return "例如：http://172.30.255.2"
        case .ruijie: return "例如：http://10.10.10.10"
        case .drcomLegacyPost: return "例如：http://172.30.255.42"
        case .customHTTP: return "支持 {username} {password} {ip}"
        }
    }
}

enum CustomHTTPMethod: String, Codable, CaseIterable, Identifiable {
    case get = "GET"
    case postForm = "POST_FORM"
    case postJSON = "POST_JSON"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .get: return "GET 请求"
        case .postForm: return "POST 表单"
        case .postJSON: return "POST JSON"
        }
    }
}

struct NetworkProfile: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var enabled: Bool
    var protocolType: PortalProtocol
    var ssid: String
    var portalURL: String
    var eportalPort: Int
    var accountPrefix: String
    var accountSuffix: String
    var srunAcId: String
    var ruijieService: String
    var customMethod: CustomHTTPMethod
    var customBodyTemplate: String
    var customCheckURL: String
    var customLogoutURL: String
    var customSuccessKeyword: String
    var username: String

    // Custom Codable decoder for seamless backward compatibility with v2/v3 saved profiles
    enum CodingKeys: String, CodingKey {
        case id, name, enabled, protocolType, ssid, portalURL, eportalPort
        case accountPrefix, accountSuffix, srunAcId, ruijieService
        case customMethod, customBodyTemplate, customCheckURL, customLogoutURL, customSuccessKeyword
        case username
    }

    init(
        id: UUID,
        name: String,
        enabled: Bool,
        protocolType: PortalProtocol,
        ssid: String,
        portalURL: String,
        eportalPort: Int,
        accountPrefix: String,
        accountSuffix: String,
        srunAcId: String = "1",
        ruijieService: String = "",
        customMethod: CustomHTTPMethod = .get,
        customBodyTemplate: String = "",
        customCheckURL: String = "",
        customLogoutURL: String = "",
        customSuccessKeyword: String = "",
        username: String = ""
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.protocolType = protocolType
        self.ssid = ssid
        self.portalURL = portalURL
        self.eportalPort = eportalPort
        self.accountPrefix = accountPrefix
        self.accountSuffix = accountSuffix
        self.srunAcId = srunAcId
        self.ruijieService = ruijieService
        self.customMethod = customMethod
        self.customBodyTemplate = customBodyTemplate
        self.customCheckURL = customCheckURL
        self.customLogoutURL = customLogoutURL
        self.customSuccessKeyword = customSuccessKeyword
        self.username = username
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        protocolType = try c.decodeIfPresent(PortalProtocol.self, forKey: .protocolType) ?? .drcomEportal
        ssid = try c.decodeIfPresent(String.self, forKey: .ssid) ?? ""
        portalURL = try c.decodeIfPresent(String.self, forKey: .portalURL) ?? "http://172.30.255.42"
        eportalPort = try c.decodeIfPresent(Int.self, forKey: .eportalPort) ?? 801
        accountPrefix = try c.decodeIfPresent(String.self, forKey: .accountPrefix) ?? ",0,"
        accountSuffix = try c.decodeIfPresent(String.self, forKey: .accountSuffix) ?? ""
        srunAcId = try c.decodeIfPresent(String.self, forKey: .srunAcId) ?? "1"
        ruijieService = try c.decodeIfPresent(String.self, forKey: .ruijieService) ?? ""
        customMethod = try c.decodeIfPresent(CustomHTTPMethod.self, forKey: .customMethod) ?? .get
        customBodyTemplate = try c.decodeIfPresent(String.self, forKey: .customBodyTemplate) ?? ""
        customCheckURL = try c.decodeIfPresent(String.self, forKey: .customCheckURL) ?? ""
        customLogoutURL = try c.decodeIfPresent(String.self, forKey: .customLogoutURL) ?? ""
        customSuccessKeyword = try c.decodeIfPresent(String.self, forKey: .customSuccessKeyword) ?? ""
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
    }

    // MARK: - Built-in Campus Presets

    struct CampusPreset: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        let makeProfile: () -> NetworkProfile
    }

    static var builtInPresets: [CampusPreset] {
        [
            CampusPreset(title: "深圳大学 · 宿舍区校园网", subtitle: "Dr.COM ePortal · 172.30.255.42") {
                defaultSZU()
            },
            CampusPreset(title: "深圳大学 · 教学区校园网", subtitle: "深澜 Srun · 172.30.255.2") {
                NetworkProfile(
                    id: UUID(),
                    name: "深大教学区（深澜）",
                    enabled: true,
                    protocolType: .srun,
                    ssid: "SZU_WLAN",
                    portalURL: "http://172.30.255.2",
                    eportalPort: 801,
                    accountPrefix: "",
                    accountSuffix: "",
                    srunAcId: "1"
                )
            },
            CampusPreset(title: "通用高校 · Dr.COM ePortal", subtitle: "支持自定义 IP、端口与运营商后缀") {
                NetworkProfile(
                    id: UUID(),
                    name: "高校 Dr.COM 网络",
                    enabled: true,
                    protocolType: .drcomEportal,
                    ssid: "",
                    portalURL: "http://10.0.0.1",
                    eportalPort: 801,
                    accountPrefix: ",0,",
                    accountSuffix: ""
                )
            },
            CampusPreset(title: "通用高校 · 深澜 Srun", subtitle: "自动加密挑战认证（xEncode + HMAC）") {
                NetworkProfile(
                    id: UUID(),
                    name: "高校深澜网络",
                    enabled: true,
                    protocolType: .srun,
                    ssid: "",
                    portalURL: "http://10.0.0.55",
                    eportalPort: 801,
                    accountPrefix: "",
                    accountSuffix: "",
                    srunAcId: "1"
                )
            },
            CampusPreset(title: "通用高校 · 锐捷 ePortal", subtitle: "支持校园网 / 运营商服务选择") {
                NetworkProfile(
                    id: UUID(),
                    name: "高校锐捷网络",
                    enabled: true,
                    protocolType: .ruijie,
                    ssid: "",
                    portalURL: "http://10.10.10.10",
                    eportalPort: 80,
                    accountPrefix: "",
                    accountSuffix: "",
                    ruijieService: ""
                )
            }
        ]
    }

    static func defaultSZU() -> NetworkProfile {
        NetworkProfile(
            id: UUID(),
            name: "深大宿舍区校园网",
            enabled: true,
            protocolType: .drcomEportal,
            ssid: "",
            portalURL: "http://172.30.255.42",
            eportalPort: 801,
            accountPrefix: ",0,",
            accountSuffix: ""
        )
    }

    static func defaultSZUTeaching() -> NetworkProfile {
        NetworkProfile(
            id: UUID(),
            name: "深大教学区校园网",
            enabled: true,
            protocolType: .srun,
            ssid: "SZU_WLAN",
            portalURL: "http://172.30.255.2",
            eportalPort: 801,
            accountPrefix: "",
            accountSuffix: "",
            srunAcId: "1"
        )
    }

    static func blankCustom() -> NetworkProfile {
        NetworkProfile(
            id: UUID(),
            name: "新的校园网",
            enabled: true,
            protocolType: .auto,
            ssid: "",
            portalURL: "",
            eportalPort: 801,
            accountPrefix: ",0,",
            accountSuffix: "",
            customMethod: .get,
            customBodyTemplate: "user_account={username}&user_password={password}&wlan_user_ip={ip}"
        )
    }

    // MARK: - Privacy-Safe Share Code (NEVER includes username or password!)

    struct SharedTemplate: Codable {
        var v: Int = 1
        var name: String
        var protocolType: PortalProtocol
        var ssid: String
        var portalURL: String
        var eportalPort: Int
        var accountPrefix: String
        var accountSuffix: String
        var srunAcId: String
        var ruijieService: String
        var customMethod: CustomHTTPMethod
        var customBodyTemplate: String
        var customCheckURL: String
        var customLogoutURL: String
        var customSuccessKeyword: String
    }

    func exportShareCode() -> String? {
        let tpl = SharedTemplate(
            name: name,
            protocolType: protocolType,
            ssid: ssid,
            portalURL: portalURL,
            eportalPort: eportalPort,
            accountPrefix: accountPrefix,
            accountSuffix: accountSuffix,
            srunAcId: srunAcId,
            ruijieService: ruijieService,
            customMethod: customMethod,
            customBodyTemplate: customBodyTemplate,
            customCheckURL: customCheckURL,
            customLogoutURL: customLogoutURL,
            customSuccessKeyword: customSuccessKeyword
        )
        guard let data = try? JSONEncoder().encode(tpl) else { return nil }
        let b64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "autonet://share/v1/\(b64)"
    }

    static func importFromShareCode(_ rawInput: String) -> NetworkProfile? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let data: Data?
        if trimmed.hasPrefix("autonet://share/v1/") {
            var b64 = String(trimmed.dropFirst("autonet://share/v1/".count))
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            let rem = b64.count % 4
            if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
            data = Data(base64Encoded: b64)
        } else {
            data = trimmed.data(using: .utf8)
        }
        guard let jsonData = data,
              let tpl = try? JSONDecoder().decode(SharedTemplate.self, from: jsonData) else {
            return nil
        }
        return NetworkProfile(
            id: UUID(),
            name: tpl.name,
            enabled: true,
            protocolType: tpl.protocolType,
            ssid: tpl.ssid,
            portalURL: tpl.portalURL,
            eportalPort: tpl.eportalPort,
            accountPrefix: tpl.accountPrefix,
            accountSuffix: tpl.accountSuffix,
            srunAcId: tpl.srunAcId,
            ruijieService: tpl.ruijieService,
            customMethod: tpl.customMethod,
            customBodyTemplate: tpl.customBodyTemplate,
            customCheckURL: tpl.customCheckURL,
            customLogoutURL: tpl.customLogoutURL,
            customSuccessKeyword: tpl.customSuccessKeyword,
            username: ""
        )
    }

    // MARK: - Endpoint Parsing

    var parsedEndpoint: (scheme: String, host: String, basePort: Int?) {
        let raw = portalURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = raw.contains("://") ? raw : "http://\(raw)"
        if let comps = URLComponents(string: normalized), let host = comps.host, !host.isEmpty {
            return (comps.scheme ?? "http", host, comps.port)
        }
        return ("http", "172.30.255.42", nil)
    }

    var baseOrigin: String {
        let ep = parsedEndpoint
        let portPart = ep.basePort.map { ":\($0)" } ?? ""
        return "\(ep.scheme)://\(ep.host)\(portPart)"
    }

    var displayEndpoint: String {
        let ep = parsedEndpoint
        if protocolType == .drcomEportal {
            return "\(ep.scheme)://\(ep.host):\(eportalPort)"
        }
        return portalURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
