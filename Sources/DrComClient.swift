import CoreWLAN
import CryptoKit
import Darwin
import Foundation

enum ConnectionState: Equatable {
    case unknown
    case checking
    case online
    case loginRequired
    case unreachable
    case loggingIn
    case error(String)

    var title: String {
        switch self {
        case .unknown: return "正在准备..."
        case .checking: return "正在检查网络..."
        case .online: return "已连上网络"
        case .loginRequired: return "尚未登录"
        case .unreachable: return "当前不是校园网"
        case .loggingIn: return "正在连接..."
        case .error(let msg): return msg
        }
    }

    var shortTitle: String {
        switch self {
        case .unknown: return "准备中"
        case .checking: return "检查中"
        case .online: return "已连接"
        case .loginRequired: return "未登录"
        case .unreachable: return "未接入"
        case .loggingIn: return "连接中"
        case .error: return "未连上"
        }
    }
}

struct PortalStatus: Equatable {
    let isOnline: Bool
    let ip: String
    let mac: String
    let uid: String
    let name: String
    let startTime: String
    let usedMinutes: Int
    let usedFlowKB: Double

    var formattedFlow: String {
        let mb = usedFlowKB / 1024.0
        if mb >= 1024.0 {
            return String(format: "%.2f GB", mb / 1024.0)
        }
        return String(format: "%.1f MB", mb)
    }

    var formattedTime: String {
        if usedMinutes >= 60 {
            let h = usedMinutes / 60
            let m = usedMinutes % 60
            return "\(h) 小时 \(m) 分"
        }
        return "\(usedMinutes) 分钟"
    }
}

struct LoginOutcome {
    let success: Bool
    let alreadyOnline: Bool
    let credentialError: Bool
    let message: String
}

struct LogoutOutcome {
    let success: Bool
    let message: String
}

struct DetectedPortal {
    let portalURL: String
    let protocolType: PortalProtocol
    let eportalPort: Int
    let srunAcId: String
    let summary: String
}

enum PortalError: LocalizedError {
    case invalidURL
    case unreachable(String)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "认证网址格式无效"
        case .unreachable(let detail):
            return "无法连接认证服务器（\(detail)）"
        case .invalidResponse(let detail):
            return "认证服务器返回异常（\(detail)）"
        }
    }
}

/// Shared low-memory portal client reusing a single proxy-bypassing URLSession across all checks.
final class PortalClient {
    static let shared = PortalClient()
    let jsVersion = "4.1.3"

    private let directSession: URLSession

    private init() {
        let config = URLSessionConfiguration.ephemeral
        // Bypass system proxies / VPNs so campus & intranet portals are always reachable directly.
        config.connectionProxyDictionary = [:]
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpMaximumConnectionsPerHost = 2
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        config.waitsForConnectivity = false
        self.directSession = URLSession(configuration: config)
    }

    // MARK: - Utilities

    static func currentWiFiSSID() -> String? {
        let ssid = CWWiFiClient.shared().interface()?.ssid()?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (ssid?.isEmpty == false) ? ssid : nil
    }

    static func encodeURIComponent(_ value: String) -> String {
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func buildQuery(_ pairs: [(String, String)]) -> String {
        pairs.map { "\(Self.encodeURIComponent($0.0))=\(Self.encodeURIComponent($0.1))" }
            .joined(separator: "&")
    }

    private func randomV() -> String {
        String(Int.random(in: 500...10499))
    }

    static func decodePortalText(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gbkEncoding = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        if let gbk = String(data: data, encoding: String.Encoding(rawValue: gbkEncoding)) {
            return gbk
        }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    static func parseJSONP(_ data: Data) throws -> [String: Any] {
        let raw = decodePortalText(data).trimmingCharacters(in: .whitespacesAndNewlines)
        if let openIdx = raw.firstIndex(of: "("),
           let closeIdx = raw.lastIndex(of: ")"),
           openIdx < closeIdx {
            let jsonSlice = String(raw[raw.index(after: openIdx)..<closeIdx])
            if let utf8Data = jsonSlice.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: utf8Data) as? [String: Any] {
                return obj
            }
        }
        if let utf8Data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: utf8Data) as? [String: Any] {
            return obj
        }
        throw PortalError.invalidResponse("响应非 JSON/JSONP 格式")
    }

    static func ipToUInt32String(_ ip: String) -> String {
        let parts = ip.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
        guard parts.count == 4,
              let a = UInt32(parts[0]),
              let b = UInt32(parts[1]),
              let c = UInt32(parts[2]),
              let d = UInt32(parts[3]) else {
            return "0"
        }
        return String((a << 24) | (b << 16) | (c << 8) | d)
    }

    static func localCampusIPv4() -> String {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return "" }
        defer { freeifaddrs(ifaddr) }

        var preferred172 = ""
        var preferred10 = ""
        var fallback = ""

        var ptr = firstAddr
        while true {
            let interface = ptr.pointee
            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let isLoopback = (flags & IFF_LOOPBACK) == IFF_LOOPBACK
            if isUp && !isLoopback, let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostname)
                    if name.hasPrefix("en") {
                        if ip.hasPrefix("172.") && preferred172.isEmpty { preferred172 = ip }
                        else if ip.hasPrefix("10.") && preferred10.isEmpty { preferred10 = ip }
                        else if fallback.isEmpty { fallback = ip }
                    }
                }
            }
            if let next = interface.ifa_next { ptr = next } else { break }
        }
        return !preferred172.isEmpty ? preferred172 : (!preferred10.isEmpty ? preferred10 : fallback)
    }

    private func isValidIPv4(_ ip: String) -> Bool {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "0.0.0.0" || trimmed == "000.000.000.000" { return false }
        let parts = trimmed.split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { Int($0).map { $0 >= 0 && $0 <= 255 } ?? false }
    }

    private func stringVal(_ dict: [String: Any], _ key: String) -> String {
        if let s = dict[key] as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = dict[key] as? NSNumber { return n.stringValue }
        return ""
    }

    private func intVal(_ dict: [String: Any], _ key: String) -> Int {
        if let n = dict[key] as? NSNumber { return n.intValue }
        if let s = dict[key] as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
        return 0
    }

    private func doubleVal(_ dict: [String: Any], _ key: String) -> Double {
        if let n = dict[key] as? NSNumber { return n.doubleValue }
        if let s = dict[key] as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
        return 0
    }

    private func performRequest(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await directSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw PortalError.invalidResponse("非 HTTP 响应")
            }
            return (data, http)
        } catch let err as PortalError {
            throw err
        } catch {
            throw PortalError.unreachable(error.localizedDescription)
        }
    }

    private func makeGETRequest(urlString: String) throws -> URLRequest {
        guard let url = URL(string: urlString) else { throw PortalError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue("no-cache", forHTTPHeaderField: "Pragma")
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
        return req
    }

    private func fetchJSONP(urlString: String) async throws -> [String: Any] {
        let req = try makeGETRequest(urlString: urlString)
        let (data, http) = try await performRequest(req)
        guard (200...299).contains(http.statusCode) else {
            throw PortalError.invalidResponse("HTTP \(http.statusCode)")
        }
        return try Self.parseJSONP(data)
    }

    private func normalizedURL(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.contains("://") ? t : "http://\(t)"
    }

    // MARK: - 3-Stage Direct Internet Probe & Portal Auto-Detection

    /// Tests direct domestic internet reachability (bypassing proxies) for the 3-stage pipeline indicator.
    func probeDirectInternet() async -> Bool {
        let probes = [
            "http://connect.rom.miui.com/generate_204",
            "http://captive.apple.com/hotspot-detect.html"
        ]
        for urlStr in probes {
            guard let req = try? makeGETRequest(urlString: urlStr) else { continue }
            if let (data, http) = try? await performRequest(req) {
                if http.statusCode == 204 { return true }
                if http.statusCode == 200 && Self.decodePortalText(data).contains("Success") { return true }
            }
        }
        return false
    }

    /// Auto-discovers the active intranet captive portal URL & protocol type.
    func detectCurrentPortal() async -> DetectedPortal? {
        // Step 1: Probe captive endpoint to catch hijacked portal redirect
        if let req = try? makeGETRequest(urlString: "http://captive.apple.com/hotspot-detect.html"),
           let (data, http) = try? await performRequest(req) {
            let finalURL = http.url?.absoluteString ?? ""
            let body = Self.decodePortalText(data)
            if !finalURL.contains("captive.apple.com") && !finalURL.isEmpty {
                return classifyPortal(urlString: finalURL, headers: http.allHeaderFields, body: body)
            }
            // Check JS/meta redirect inside hijacked 200 HTML
            if !body.contains("Success"), let redirected = extractRedirectURL(from: body) {
                if let rReq = try? makeGETRequest(urlString: redirected),
                   let (rData, rHttp) = try? await performRequest(rReq) {
                    return classifyPortal(
                        urlString: rHttp.url?.absoluteString ?? redirected,
                        headers: rHttp.allHeaderFields,
                        body: Self.decodePortalText(rData)
                    )
                }
                return classifyPortal(urlString: redirected, headers: [:], body: body)
            }
        }

        // Step 2: If already online (so captive.apple.com wasn't hijacked), probe common campus portal endpoints
        let commonTargets = ["http://172.30.255.42/", "http://172.30.255.2/"]
        for target in commonTargets {
            if let req = try? makeGETRequest(urlString: target),
               let (data, http) = try? await performRequest(req) {
                let body = Self.decodePortalText(data)
                if let detected = classifyPortal(urlString: http.url?.absoluteString ?? target, headers: http.allHeaderFields, body: body) {
                    return detected
                }
            }
        }
        return nil
    }

    private func extractRedirectURL(from html: String) -> String? {
        let patterns = [
            #"location\.href\s*=\s*['"](https?://[^'"]+)['"]"#,
            #"window\.location\s*=\s*['"](https?://[^'"]+)['"]"#,
            #"URL=(https?://[^"'>\s]+)"#
        ]
        for pat in patterns {
            if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html) {
                return String(html[range])
            }
        }
        return nil
    }

    private func classifyPortal(urlString: String, headers: [AnyHashable: Any], body: String) -> DetectedPortal? {
        let comps = URLComponents(string: normalizedURL(urlString))
        guard let host = comps?.host, !host.isEmpty else { return nil }
        let scheme = comps?.scheme ?? "http"
        let portPart = comps?.port.map { ":\($0)" } ?? ""
        let origin = "\(scheme)://\(host)\(portPart)"

        let serverHeader = (headers.first { ($0.key as? String)?.lowercased() == "server" }?.value as? String ?? "").lowercased()
        let lowerBody = body.lowercased()
        let lowerURL = urlString.lowercased()

        // 1. Srun detection
        if lowerURL.contains("srun_portal") || lowerBody.contains("srun_portal") || lowerBody.contains("get_challenge") {
            let acId = comps?.queryItems?.first(where: { $0.name == "ac_id" })?.value ?? "1"
            return DetectedPortal(portalURL: origin, protocolType: .srun, eportalPort: 801, srunAcId: acId, summary: "识别为深澜 Srun（\(origin)，ac_id=\(acId)）")
        }

        // 2. Ruijie ePortal detection
        if lowerURL.contains("eportal/index.jsp") || lowerBody.contains("interface.do") || lowerBody.contains("ruijie") {
            return DetectedPortal(portalURL: origin, protocolType: .ruijie, eportalPort: 80, srunAcId: "1", summary: "识别为锐捷 Ruijie ePortal（\(origin)）")
        }

        // 3. Dr.COM ePortal vs Legacy detection
        if serverHeader.contains("drcom") || lowerBody.contains("dr.com") || lowerBody.contains("a41.js") || lowerBody.contains("eportal") {
            let isEportal = lowerBody.contains("a41.js") || lowerBody.contains("eportal") || lowerBody.contains("801")
            return DetectedPortal(
                portalURL: origin,
                protocolType: isEportal ? .drcomEportal : .drcomLegacyPost,
                eportalPort: 801,
                srunAcId: "1",
                summary: isEportal ? "识别为 Dr.COM ePortal（\(origin):801）" : "识别为 Dr.COM 经典表单（\(origin)）"
            )
        }

        return DetectedPortal(portalURL: urlString, protocolType: .customHTTP, eportalPort: 801, srunAcId: "1", summary: "发现门户地址 \(origin)（已设为自定义模式）")
    }

    // MARK: - Automatic Protocol Resolution (Zero Jargon for Users!)

    private var resolvedProtocolCache: [String: PortalProtocol] = [:]

    /// Automatically probes a portal host to identify Dr.COM ePortal / Srun / Ruijie / Dr.COM Legacy without asking the user.
    func resolveProtocol(for profile: NetworkProfile) async -> PortalProtocol {
        if profile.protocolType != .auto {
            return profile.protocolType
        }
        let origin = profile.baseOrigin
        if let cached = resolvedProtocolCache[origin] {
            return cached
        }

        // 1. Try Dr.COM ePortal (/drcom/chkstatus)
        if let _ = try? await fetchJSONP(urlString: "\(origin)/drcom/chkstatus?callback=dr1002&jsVersion=\(jsVersion)&v=\(randomV())&lang=zh") {
            resolvedProtocolCache[origin] = .drcomEportal
            return .drcomEportal
        }

        // 2. Try Srun (/cgi-bin/rad_user_info)
        let ts = String(Int(Date().timeIntervalSince1970 * 1000))
        if let json = try? await fetchJSONP(urlString: "\(origin)/cgi-bin/rad_user_info?callback=jQuery1124_\(ts)&_=\(ts)"),
           json["error"] != nil {
            resolvedProtocolCache[origin] = .srun
            return .srun
        }

        // 3. Try Ruijie (/eportal/InterFace.do)
        if let req = try? makeGETRequest(urlString: "\(origin)/eportal/InterFace.do?method=getOnlineUserInfo"),
           let (data, http) = try? await performRequest(req),
           (200...299).contains(http.statusCode),
           let json = try? Self.parseJSONP(data),
           json["result"] != nil {
            resolvedProtocolCache[origin] = .ruijie
            return .ruijie
        }

        // 4. Inspect root page HTML
        if let req = try? makeGETRequest(urlString: normalizedURL(profile.portalURL)),
           let (data, http) = try? await performRequest(req),
           let detected = classifyPortal(urlString: http.url?.absoluteString ?? profile.portalURL, headers: http.allHeaderFields, body: Self.decodePortalText(data)),
           detected.protocolType != .customHTTP {
            resolvedProtocolCache[origin] = detected.protocolType
            return detected.protocolType
        }

        return .drcomEportal
    }

    // MARK: - Unified Multi-Protocol API

    func checkStatus(profile: NetworkProfile) async throws -> PortalStatus {
        let effective = await resolveProtocol(for: profile)
        switch effective {
        case .auto, .drcomEportal:
            return try await checkEportalStatus(profile: profile)
        case .srun:
            return try await checkSrunStatus(profile: profile)
        case .ruijie:
            return try await checkRuijieStatus(profile: profile)
        case .drcomLegacyPost:
            return try await checkLegacyDrcomStatus(profile: profile)
        case .customHTTP:
            return try await checkCustomStatus(profile: profile)
        }
    }

    func login(profile: NetworkProfile, username: String, password: String, status: PortalStatus?) async throws -> LoginOutcome {
        let effective = await resolveProtocol(for: profile)
        switch effective {
        case .auto, .drcomEportal:
            return try await loginEportal(profile: profile, username: username, password: password, status: status)
        case .srun:
            return try await loginSrun(profile: profile, username: username, password: password, status: status)
        case .ruijie:
            return try await loginRuijie(profile: profile, username: username, password: password)
        case .drcomLegacyPost:
            return try await loginLegacyDrcom(profile: profile, username: username, password: password)
        case .customHTTP:
            return try await loginCustom(profile: profile, username: username, password: password, status: status)
        }
    }

    func logout(profile: NetworkProfile, account: String, status: PortalStatus?, unbindMac: Bool = true) async throws -> LogoutOutcome {
        let effective = await resolveProtocol(for: profile)
        switch effective {
        case .auto, .drcomEportal:
            return try await logoutEportal(profile: profile, account: account, status: status, unbindMac: unbindMac)
        case .srun:
            return try await logoutSrun(profile: profile, account: account, status: status)
        case .ruijie:
            return try await logoutRuijie(profile: profile)
        case .drcomLegacyPost:
            return try await logoutLegacyDrcom(profile: profile)
        case .customHTTP:
            return try await logoutCustom(profile: profile, status: status)
        }
    }

    // MARK: - Protocol 1: Dr.COM ePortal

    private func checkEportalStatus(profile: NetworkProfile) async throws -> PortalStatus {
        let query = buildQuery([
            ("callback", "dr1002"),
            ("jsVersion", jsVersion),
            ("v", randomV()),
            ("lang", "zh")
        ])
        let url = "\(profile.baseOrigin)/drcom/chkstatus?\(query)"
        let json = try await fetchJSONP(urlString: url)

        let result = intVal(json, "result")
        let candidates = [stringVal(json, "v46ip"), stringVal(json, "ss5"), stringVal(json, "v4ip"), Self.localCampusIPv4()]
        let ip = candidates.first(where: isValidIPv4) ?? ""

        let rawMacCandidates = [stringVal(json, "ss4"), stringVal(json, "olmac")]
        let cleanMac = rawMacCandidates
            .map { $0.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "") }
            .first(where: { !$0.isEmpty && $0 != "000000000000" && $0 != "111111111111" }) ?? "000000000000"

        return PortalStatus(
            isOnline: result == 1,
            ip: ip,
            mac: cleanMac,
            uid: stringVal(json, "uid"),
            name: stringVal(json, "NID"),
            startTime: stringVal(json, "stime"),
            usedMinutes: intVal(json, "time"),
            usedFlowKB: doubleVal(json, "flow")
        )
    }

    private func loginEportal(profile: NetworkProfile, username: String, password: String, status: PortalStatus?) async throws -> LoginOutcome {
        let ep = profile.parsedEndpoint
        let resolvedIP = (status.map { isValidIPv4($0.ip) ? $0.ip : "" } ?? "")
        let finalIP = resolvedIP.isEmpty ? Self.localCampusIPv4() : resolvedIP
        guard isValidIPv4(finalIP) else {
            return LoginOutcome(success: false, alreadyOnline: false, credentialError: false, message: "未能获取本机内网 IP 地址")
        }

        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = profile.accountPrefix
        let suffix = profile.accountSuffix
        let userWithSuffix = (!suffix.isEmpty && !cleanUser.hasSuffix(suffix)) ? (cleanUser + suffix) : cleanUser
        let fullAccount = (!prefix.isEmpty && !userWithSuffix.hasPrefix(prefix)) ? (prefix + userWithSuffix) : userWithSuffix

        let cleanMac = (status?.mac.isEmpty == false ? status!.mac : "000000000000")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")

        let query = buildQuery([
            ("callback", "dr1003"),
            ("login_method", "1"),
            ("user_account", fullAccount),
            ("user_password", password),
            ("wlan_user_ip", finalIP),
            ("wlan_user_ipv6", ""),
            ("wlan_user_mac", cleanMac),
            ("wlan_ac_ip", ""),
            ("wlan_ac_name", ""),
            ("jsVersion", jsVersion),
            ("terminal_type", "1"),
            ("lang", "zh"),
            ("v", randomV())
        ])

        let apiPort = profile.eportalPort > 0 ? profile.eportalPort : 801
        let url = "\(ep.scheme)://\(ep.host):\(apiPort)/eportal/portal/login?\(query)"
        let json = try await fetchJSONP(urlString: url)

        let resultStr = stringVal(json, "result").lowercased()
        let retCode = intVal(json, "ret_code")
        let serverMsg = stringVal(json, "msg")

        if resultStr == "1" || resultStr == "ok" {
            return LoginOutcome(success: true, alreadyOnline: false, credentialError: false, message: serverMsg.isEmpty ? "校园网登录成功" : serverMsg)
        }
        if retCode == 2 {
            return LoginOutcome(success: true, alreadyOnline: true, credentialError: false, message: "终端 IP 已经在线")
        }

        let humanMsg = describePortalError(retCode: retCode, serverMsg: serverMsg)
        return LoginOutcome(success: false, alreadyOnline: false, credentialError: isCredentialError(msg: humanMsg), message: humanMsg)
    }

    private func logoutEportal(profile: NetworkProfile, account: String, status: PortalStatus?, unbindMac: Bool) async throws -> LogoutOutcome {
        let ep = profile.parsedEndpoint
        let apiPort = profile.eportalPort > 0 ? profile.eportalPort : 801
        let resolvedIP = (status.map { isValidIPv4($0.ip) ? $0.ip : "" } ?? "")
        let finalIP = resolvedIP.isEmpty ? Self.localCampusIPv4() : resolvedIP
        let cleanMac = (status?.mac.isEmpty == false ? status!.mac : "000000000000")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")

        if unbindMac && !account.isEmpty && isValidIPv4(finalIP) {
            let unbindQuery = buildQuery([
                ("callback", "dr1004"),
                ("user_account", account),
                ("wlan_user_mac", cleanMac.uppercased()),
                ("wlan_user_ip", Self.ipToUInt32String(finalIP)),
                ("jsVersion", jsVersion),
                ("v", randomV()),
                ("lang", "zh")
            ])
            let unbindURL = "\(ep.scheme)://\(ep.host):\(apiPort)/eportal/portal/mac/unbind?\(unbindQuery)"
            if let json = try? await fetchJSONP(urlString: unbindURL) {
                let res = stringVal(json, "result").lowercased()
                if res == "1" || res == "ok" {
                    return LogoutOutcome(success: true, message: "已注销并解绑 MAC")
                }
            }
        }

        let logoutQuery = buildQuery([
            ("callback", "dr1005"),
            ("login_method", "1"),
            ("user_account", "drcom"),
            ("user_password", "123"),
            ("ac_logout", "0"),
            ("register_mode", "1"),
            ("wlan_user_ip", finalIP),
            ("wlan_user_ipv6", ""),
            ("wlan_vlan_id", "1"),
            ("wlan_user_mac", cleanMac),
            ("wlan_ac_ip", ""),
            ("wlan_ac_name", ""),
            ("jsVersion", jsVersion),
            ("v", randomV()),
            ("lang", "zh")
        ])
        let logoutURL = "\(ep.scheme)://\(ep.host):\(apiPort)/eportal/portal/logout?\(logoutQuery)"
        let json = try await fetchJSONP(urlString: logoutURL)
        let res = stringVal(json, "result").lowercased()
        let msg = stringVal(json, "msg")
        return LogoutOutcome(success: res == "1" || res == "ok", message: msg.isEmpty ? ((res == "1" || res == "ok") ? "已注销校园网" : "注销失败") : msg)
    }

    // MARK: - Protocol 2: 深澜 Srun (xEncode + HMAC-MD5 + SHA1 + Custom Base64)

    static let srunAlphabet = Array("LVoJPiCN2R8G90yg+hmFHuacZ1OWMnrsSTXkYpUq/3dlbfKwv6xztjI7DeBE45QA")

    static func srunBase64(_ bytes: [UInt8]) -> String {
        guard !bytes.isEmpty else { return "" }
        var out = ""
        let alpha = srunAlphabet
        var i = 0
        while i < bytes.count {
            let b0 = Int(bytes[i])
            let hasB1 = (i + 1) < bytes.count
            let hasB2 = (i + 2) < bytes.count
            let b1 = hasB1 ? Int(bytes[i + 1]) : 0
            let b2 = hasB2 ? Int(bytes[i + 2]) : 0
            let triple = (b0 << 16) | (b1 << 8) | b2
            out.append(alpha[(triple >> 18) & 0x3F])
            out.append(alpha[(triple >> 12) & 0x3F])
            out.append(hasB1 ? alpha[(triple >> 6) & 0x3F] : "=")
            out.append(hasB2 ? alpha[triple & 0x3F] : "=")
            i += 3
        }
        return out
    }

    static func srunXEncode(str: String, key: String) -> [UInt8] {
        let msgBytes = Array(str.utf8)
        guard !msgBytes.isEmpty else { return [] }

        func pack(_ bytes: [UInt8], appendLen: Bool) -> [UInt32] {
            var res: [UInt32] = []
            var i = 0
            while i < bytes.count {
                let b0 = UInt32(bytes[i])
                let b1 = (i + 1 < bytes.count) ? (UInt32(bytes[i + 1]) << 8) : 0
                let b2 = (i + 2 < bytes.count) ? (UInt32(bytes[i + 2]) << 16) : 0
                let b3 = (i + 3 < bytes.count) ? (UInt32(bytes[i + 3]) << 24) : 0
                res.append(b0 | b1 | b2 | b3)
                i += 4
            }
            if appendLen { res.append(UInt32(bytes.count)) }
            return res
        }

        var v = pack(msgBytes, appendLen: true)
        var k = pack(Array(key.utf8), appendLen: false)
        while k.count < 4 { k.append(0) }

        let n = v.count - 1
        var z = v[n]
        var y = v[0]
        let c: UInt32 = 0x86014019 | 0x183639A0
        let q = 6 + 52 / (n + 1)
        var d: UInt32 = 0

        for _ in 0..<q {
            d = d &+ c
            let e = Int((d >> 2) & 3)
            for p in 0..<n {
                y = v[p + 1]
                let m1 = (z >> 5) ^ (y << 2)
                let m2 = ((y >> 3) ^ (z << 4)) ^ (d ^ y)
                let m3 = k[(p & 3) ^ e] ^ z
                let m = m1 &+ m2 &+ m3
                v[p] = v[p] &+ m
                z = v[p]
            }
            y = v[0]
            let m1 = (z >> 5) ^ (y << 2)
            let m2 = ((y >> 3) ^ (z << 4)) ^ (d ^ y)
            let m3 = k[(n & 3) ^ e] ^ z
            let m = m1 &+ m2 &+ m3
            v[n] = v[n] &+ m
            z = v[n]
        }

        var out: [UInt8] = []
        out.reserveCapacity(v.count * 4)
        for word in v {
            out.append(UInt8(word & 0xFF))
            out.append(UInt8((word >> 8) & 0xFF))
            out.append(UInt8((word >> 16) & 0xFF))
            out.append(UInt8((word >> 24) & 0xFF))
        }
        return out
    }

    static func srunHMACMD5(password: String, token: String) -> String {
        let key = SymmetricKey(data: Data(token.utf8))
        let mac = HMAC<Insecure.MD5>.authenticationCode(for: Data(password.utf8), using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    static func srunSHA1(_ input: String) -> String {
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func srunEscapeJSON(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func checkSrunStatus(profile: NetworkProfile) async throws -> PortalStatus {
        let ts = String(Int(Date().timeIntervalSince1970 * 1000))
        let cb = "jQuery11240\(Int.random(in: 100000...999999))_\(ts)"
        let query = buildQuery([("callback", cb), ("_", ts)])
        let url = "\(profile.baseOrigin)/cgi-bin/rad_user_info?\(query)"
        let json = try await fetchJSONP(urlString: url)

        let err = stringVal(json, "error").lowercased()
        let isOnline = (err == "ok")
        let ip = [stringVal(json, "online_ip"), stringVal(json, "client_ip"), Self.localCampusIPv4()]
            .first(where: isValidIPv4) ?? ""
        let bytes = doubleVal(json, "sum_bytes")
        let secs = intVal(json, "sum_seconds")

        return PortalStatus(
            isOnline: isOnline,
            ip: ip,
            mac: stringVal(json, "user_mac").replacingOccurrences(of: ":", with: ""),
            uid: stringVal(json, "user_name"),
            name: stringVal(json, "real_name"),
            startTime: "",
            usedMinutes: secs / 60,
            usedFlowKB: bytes / 1024.0
        )
    }

    private func loginSrun(profile: NetworkProfile, username: String, password: String, status: PortalStatus?) async throws -> LoginOutcome {
        let fullUser = username.trimmingCharacters(in: .whitespacesAndNewlines) + profile.accountSuffix
        let acId = profile.srunAcId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "1" : profile.srunAcId
        let initIP = (status.map { isValidIPv4($0.ip) ? $0.ip : "" } ?? "")
        let ts = String(Int(Date().timeIntervalSince1970 * 1000))
        let cb1 = "jQuery11240\(Int.random(in: 100000...999999))_\(ts)"

        // Step 1: get_challenge
        let chQuery = buildQuery([
            ("callback", cb1),
            ("username", fullUser),
            ("ip", initIP),
            ("_", ts)
        ])
        let chJson = try await fetchJSONP(urlString: "\(profile.baseOrigin)/cgi-bin/get_challenge?\(chQuery)")
        let token = stringVal(chJson, "challenge")
        let ip = [stringVal(chJson, "client_ip"), initIP, Self.localCampusIPv4()].first(where: isValidIPv4) ?? ""
        guard !token.isEmpty else {
            return LoginOutcome(success: false, alreadyOnline: false, credentialError: false, message: "深澜 get_challenge 未返回令牌")
        }

        // Step 2: compute encrypted info + hmd5 + chksum
        let infoJSON = "{\"username\":\"\(srunEscapeJSON(fullUser))\",\"password\":\"\(srunEscapeJSON(password))\",\"ip\":\"\(ip)\",\"acid\":\"\(acId)\",\"enc_ver\":\"srun_bx1\"}"
        let info = "{SRBX1}" + Self.srunBase64(Self.srunXEncode(str: infoJSON, key: token))
        let hmd5 = Self.srunHMACMD5(password: password, token: token)
        let chkstr = "\(token)\(fullUser)\(token)\(hmd5)\(token)\(acId)\(token)\(ip)\(token)200\(token)1\(token)\(info)"
        let chksum = Self.srunSHA1(chkstr)

        let cb2 = "jQuery11240\(Int.random(in: 100000...999999))_\(ts)"
        let loginQuery = buildQuery([
            ("callback", cb2),
            ("action", "login"),
            ("username", fullUser),
            ("password", "{MD5}\(hmd5)"),
            ("os", "Mac OS"),
            ("name", "Macintosh"),
            ("double_stack", "0"),
            ("chksum", chksum),
            ("info", info),
            ("ac_id", acId),
            ("ip", ip),
            ("n", "200"),
            ("type", "1"),
            ("_", ts)
        ])

        let resJson = try await fetchJSONP(urlString: "\(profile.baseOrigin)/cgi-bin/srun_portal?\(loginQuery)")
        let err = stringVal(resJson, "error").lowercased()
        let sucMsg = stringVal(resJson, "suc_msg")
        let errMsg = stringVal(resJson, "error_msg")
        let resText = stringVal(resJson, "res")

        if err == "ok" || resText.lowercased() == "ok" || sucMsg.contains("login_ok") {
            return LoginOutcome(success: true, alreadyOnline: false, credentialError: false, message: "深澜校园网登录成功")
        }
        let msg = !errMsg.isEmpty ? errMsg : (!err.isEmpty ? err : "深澜认证失败")
        return LoginOutcome(success: false, alreadyOnline: false, credentialError: isCredentialError(msg: msg), message: msg)
    }

    private func logoutSrun(profile: NetworkProfile, account: String, status: PortalStatus?) async throws -> LogoutOutcome {
        let acId = profile.srunAcId.isEmpty ? "1" : profile.srunAcId
        let ip = (status.map { isValidIPv4($0.ip) ? $0.ip : "" } ?? Self.localCampusIPv4())
        let ts = String(Int(Date().timeIntervalSince1970 * 1000))
        let cb = "jQuery11240\(Int.random(in: 100000...999999))_\(ts)"
        let query = buildQuery([
            ("callback", cb),
            ("action", "logout"),
            ("username", account),
            ("ip", ip),
            ("ac_id", acId),
            ("_", ts)
        ])
        let json = try await fetchJSONP(urlString: "\(profile.baseOrigin)/cgi-bin/srun_portal?\(query)")
        let ok = stringVal(json, "error").lowercased() == "ok" || stringVal(json, "res").lowercased() == "ok"
        let msg = stringVal(json, "error_msg")
        return LogoutOutcome(success: ok, message: ok ? "已注销深澜校园网" : (msg.isEmpty ? "注销失败" : msg))
    }

    // MARK: - Protocol 3: 锐捷 Ruijie ePortal

    private func checkRuijieStatus(profile: NetworkProfile) async throws -> PortalStatus {
        let url = "\(profile.baseOrigin)/eportal/InterFace.do?method=getOnlineUserInfo"
        let req = try makeGETRequest(urlString: url)
        let (data, _) = try await performRequest(req)
        let json = (try? Self.parseJSONP(data)) ?? [:]
        let result = stringVal(json, "result").lowercased()
        let isOnline = (result == "success")
        let ip = [stringVal(json, "userIp"), Self.localCampusIPv4()].first(where: isValidIPv4) ?? ""
        return PortalStatus(
            isOnline: isOnline,
            ip: ip,
            mac: stringVal(json, "userMac").replacingOccurrences(of: ":", with: ""),
            uid: stringVal(json, "userId"),
            name: stringVal(json, "userName"),
            startTime: "",
            usedMinutes: 0,
            usedFlowKB: 0
        )
    }

    private func loginRuijie(profile: NetworkProfile, username: String, password: String) async throws -> LoginOutcome {
        // Attempt to capture queryString from captive redirect if present
        var queryString = ""
        if let probeReq = try? makeGETRequest(urlString: "http://captive.apple.com/hotspot-detect.html"),
           let (pData, pHttp) = try? await performRequest(probeReq) {
            let pURL = pHttp.url?.absoluteString ?? extractRedirectURL(from: Self.decodePortalText(pData)) ?? ""
            if let qIdx = pURL.firstIndex(of: "?") {
                queryString = String(pURL[pURL.index(after: qIdx)...])
            }
        }

        guard let url = URL(string: "\(profile.baseOrigin)/eportal/InterFace.do?method=login") else {
            throw PortalError.invalidURL
        }
        let body = buildQuery([
            ("userId", username.trimmingCharacters(in: .whitespacesAndNewlines) + profile.accountSuffix),
            ("password", password),
            ("service", profile.ruijieService),
            ("queryString", queryString),
            ("operatorPwd", ""),
            ("operatorUserId", ""),
            ("validcode", ""),
            ("passwordEncrypt", "false")
        ])
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = body.data(using: .utf8)

        let (data, _) = try await performRequest(req)
        let json = try Self.parseJSONP(data)
        let result = stringVal(json, "result").lowercased()
        let msg = stringVal(json, "message")
        if result == "success" {
            return LoginOutcome(success: true, alreadyOnline: false, credentialError: false, message: msg.isEmpty ? "锐捷校园网登录成功" : msg)
        }
        let finalMsg = msg.isEmpty ? "锐捷认证失败" : msg
        return LoginOutcome(success: false, alreadyOnline: false, credentialError: isCredentialError(msg: finalMsg), message: finalMsg)
    }

    private func logoutRuijie(profile: NetworkProfile) async throws -> LogoutOutcome {
        let req = try makeGETRequest(urlString: "\(profile.baseOrigin)/eportal/InterFace.do?method=logout")
        let (data, _) = try await performRequest(req)
        let json = (try? Self.parseJSONP(data)) ?? [:]
        let ok = stringVal(json, "result").lowercased() == "success"
        return LogoutOutcome(success: ok, message: ok ? "已注销锐捷校园网" : "注销失败")
    }

    // MARK: - Protocol 4: Legacy Dr.COM Web POST

    private func extractJSField(_ html: String, key: String) -> String {
        let pattern = "\(key)\\s*=\\s*'([^']*)'"
        if let range = html.range(of: pattern, options: .regularExpression) {
            let sub = String(html[range])
            if let firstQuote = sub.firstIndex(of: "'"),
               let lastQuote = sub.lastIndex(of: "'"),
               firstQuote < lastQuote {
                return String(sub[sub.index(after: firstQuote)..<lastQuote]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return ""
    }

    private func checkLegacyDrcomStatus(profile: NetworkProfile) async throws -> PortalStatus {
        let req = try makeGETRequest(urlString: normalizedURL(profile.portalURL))
        let (data, _) = try await performRequest(req)
        let html = Self.decodePortalText(data)

        let isLoggedIn = html.contains("Dr.COMWebLoginID_1.htm")
            || html.contains("Dr.COMWebLoginID_3.htm")
            || (html.contains("注销") && !html.contains("type=\"password\"") && !html.contains("type='password'"))

        let ip = [extractJSField(html, key: "v4ip"), extractJSField(html, key: "v46ip"), Self.localCampusIPv4()]
            .first(where: isValidIPv4) ?? ""
        let mac = extractJSField(html, key: "olmac")

        return PortalStatus(
            isOnline: isLoggedIn,
            ip: ip,
            mac: mac.isEmpty ? "000000000000" : mac,
            uid: extractJSField(html, key: "uid"),
            name: extractJSField(html, key: "NID"),
            startTime: extractJSField(html, key: "stime"),
            usedMinutes: Int(extractJSField(html, key: "time")) ?? 0,
            usedFlowKB: Double(extractJSField(html, key: "flow")) ?? 0
        )
    }

    private func loginLegacyDrcom(profile: NetworkProfile, username: String, password: String) async throws -> LoginOutcome {
        guard let url = URL(string: normalizedURL(profile.portalURL)) else { throw PortalError.invalidURL }
        let fullUser = username.trimmingCharacters(in: .whitespacesAndNewlines) + profile.accountSuffix
        let formBody = buildQuery([
            ("DDDDD", fullUser), ("upass", password), ("0MKKey", "123456"),
            ("R1", "0"), ("R2", ""), ("R3", "0"), ("R6", "0"), ("para", "00")
        ])
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = formBody.data(using: .utf8)

        let (data, _) = try await performRequest(req)
        let html = Self.decodePortalText(data)
        if html.contains("Dr.COMWebLoginID_3.htm") || html.contains("Dr.COMWebLoginID_1.htm") || html.contains("成功登录") {
            return LoginOutcome(success: true, alreadyOnline: false, credentialError: false, message: "校园网登录成功")
        }
        return LoginOutcome(success: false, alreadyOnline: false, credentialError: html.contains("密码") || html.contains("Msg=01"), message: "经典表单认证未返回成功页面")
    }

    private func logoutLegacyDrcom(profile: NetworkProfile) async throws -> LogoutOutcome {
        let req = try makeGETRequest(urlString: "\(profile.baseOrigin)/F.htm")
        _ = try await performRequest(req)
        return LogoutOutcome(success: true, message: "已发送注销请求")
    }

    // MARK: - Protocol 5: Custom HTTP Portal

    private func expandTemplate(_ template: String, username: String, password: String, ip: String, mac: String, urlEncode: Bool) -> String {
        let enc: (String) -> String = urlEncode ? Self.encodeURIComponent : { $0 }
        return template
            .replacingOccurrences(of: "{username}", with: enc(username))
            .replacingOccurrences(of: "{password}", with: enc(password))
            .replacingOccurrences(of: "{ip}", with: enc(ip))
            .replacingOccurrences(of: "{mac}", with: enc(mac))
    }

    private func checkCustomStatus(profile: NetworkProfile) async throws -> PortalStatus {
        let ip = Self.localCampusIPv4()
        let checkURL = profile.customCheckURL.trimmingCharacters(in: .whitespacesAndNewlines)

        if !checkURL.isEmpty {
            let req = try makeGETRequest(urlString: normalizedURL(checkURL))
            let (data, http) = try await performRequest(req)
            let body = Self.decodePortalText(data)
            let keyword = profile.customSuccessKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
            let online = !keyword.isEmpty ? body.contains(keyword) : (http.statusCode == 204 || (http.statusCode == 200 && body.contains("Success")))
            return PortalStatus(isOnline: online, ip: ip, mac: "000000000000", uid: profile.username, name: "", startTime: "", usedMinutes: 0, usedFlowKB: 0)
        }

        let probeReq = try makeGETRequest(urlString: "\(profile.baseOrigin)/")
        _ = try await performRequest(probeReq)
        let online = await probeDirectInternet()
        return PortalStatus(isOnline: online, ip: ip, mac: "000000000000", uid: profile.username, name: "", startTime: "", usedMinutes: 0, usedFlowKB: 0)
    }

    private func loginCustom(profile: NetworkProfile, username: String, password: String, status: PortalStatus?) async throws -> LoginOutcome {
        let ip = (status?.ip.isEmpty == false ? status!.ip : Self.localCampusIPv4())
        let mac = status?.mac ?? "000000000000"
        let fullUser = username.trimmingCharacters(in: .whitespacesAndNewlines) + profile.accountSuffix
        let expandedURL = expandTemplate(normalizedURL(profile.portalURL), username: fullUser, password: password, ip: ip, mac: mac, urlEncode: true)
        guard let url = URL(string: expandedURL) else { throw PortalError.invalidURL }

        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        switch profile.customMethod {
        case .get:
            req.httpMethod = "GET"
        case .postForm:
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = expandTemplate(profile.customBodyTemplate, username: fullUser, password: password, ip: ip, mac: mac, urlEncode: true).data(using: .utf8)
        case .postJSON:
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = expandTemplate(profile.customBodyTemplate, username: fullUser, password: password, ip: ip, mac: mac, urlEncode: false).data(using: .utf8)
        }

        let (data, http) = try await performRequest(req)
        let text = Self.decodePortalText(data)
        let keyword = profile.customSuccessKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let success = !keyword.isEmpty ? text.contains(keyword) : (200...299).contains(http.statusCode)
        if success {
            return LoginOutcome(success: true, alreadyOnline: false, credentialError: false, message: "自定义认证请求已成功")
        }
        return LoginOutcome(success: false, alreadyOnline: false, credentialError: isCredentialError(msg: text), message: "自定义认证未匹配成功条件（HTTP \(http.statusCode)）")
    }

    private func logoutCustom(profile: NetworkProfile, status: PortalStatus?) async throws -> LogoutOutcome {
        let logoutStr = profile.customLogoutURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !logoutStr.isEmpty else {
            return LogoutOutcome(success: false, message: "当前自定义配置未填写注销网址")
        }
        let expanded = expandTemplate(normalizedURL(logoutStr), username: profile.username, password: "", ip: status?.ip ?? Self.localCampusIPv4(), mac: status?.mac ?? "000000000000", urlEncode: true)
        _ = try await performRequest(try makeGETRequest(urlString: expanded))
        return LogoutOutcome(success: true, message: "已发送自定义注销请求")
    }

    // MARK: - Error Helpers

    private func describePortalError(retCode: Int, serverMsg: String) -> String {
        if !serverMsg.isEmpty { return serverMsg }
        switch retCode {
        case 1, 4: return "账号或密码错误，或账号状态异常"
        case 2: return "终端 IP 已经在线"
        case 3: return "认证系统繁忙，请稍后再试"
        case 5, 6: return "AC 认证挑战失败或超时"
        case 7, 8: return "Radius 认证失败或超时"
        case 11: return "认证服务器返回其他错误"
        case 998: return "Portal 协议参数不全"
        default: return "认证失败（错误码 \(retCode)）"
        }
    }

    private func isCredentialError(msg: String) -> Bool {
        let lower = msg.lowercased()
        let keywords = ["密码", "账号", "password", "userid", "ldap", "认证失败", "停机", "欠费", "不存在", "e2553", "e2531"]
        return keywords.contains(where: { lower.contains($0) })
    }
}
