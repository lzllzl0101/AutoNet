using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using AutoNet.Models;

namespace AutoNet.Services
{
    public enum ConnectionStateKind
    {
        Unknown,
        Checking,
        Online,
        LoginRequired,
        Unreachable,
        LoggingIn,
        Error
    }

    public sealed class PortalStatus
    {
        public bool IsOnline { get; set; }
        public string Ip { get; set; } = "";
        public string Mac { get; set; } = "000000000000";
        public string Uid { get; set; } = "";
        public string Name { get; set; } = "";
        public string StartTime { get; set; } = "";
        public int UsedMinutes { get; set; }
        public double UsedFlowKB { get; set; }

        public string FormattedFlow
        {
            get
            {
                double mb = UsedFlowKB / 1024.0;
                if (mb >= 1024.0) return string.Format(CultureInfo.InvariantCulture, "{0:F2} GB", mb / 1024.0);
                return string.Format(CultureInfo.InvariantCulture, "{0:F1} MB", mb);
            }
        }

        public string FormattedTime
        {
            get
            {
                if (UsedMinutes >= 60) return $"{UsedMinutes / 60} 小时 {UsedMinutes % 60} 分";
                return $"{UsedMinutes} 分钟";
            }
        }
    }

    public sealed class LoginOutcome
    {
        public bool Success { get; set; }
        public bool AlreadyOnline { get; set; }
        public bool CredentialError { get; set; }
        public string Message { get; set; } = "";
    }

    public sealed class LogoutOutcome
    {
        public bool Success { get; set; }
        public string Message { get; set; } = "";
    }

    public sealed class DetectedPortal
    {
        public string PortalURL { get; set; } = "";
        public string ProtocolType { get; set; } = PortalProtocolIds.Auto;
        public int EportalPort { get; set; } = 801;
        public string SrunAcId { get; set; } = "1";
        public string Summary { get; set; } = "";
    }

    public sealed class PortalUnreachableException : Exception
    {
        public PortalUnreachableException(string message, Exception inner = null) : base(message, inner) { }
    }

    /// <summary>
    /// Shared low-memory portal client reusing a single proxy-bypassing HttpClient.
    /// Full protocol parity with macOS AutoNet: Dr.COM ePortal, Srun, Ruijie, Dr.COM Legacy POST, Custom HTTP.
    /// </summary>
    public sealed class PortalClient
    {
        public static readonly PortalClient Shared = new PortalClient();
        public const string JsVersion = "4.1.3";

        private readonly HttpClient _directClient;
        private readonly ConcurrentDictionary<string, string> _resolvedProtocolCache = new ConcurrentDictionary<string, string>();
        private readonly Random _rng = new Random();
        private readonly object _rngLock = new object();

        private PortalClient()
        {
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            var handler = new HttpClientHandler
            {
                UseProxy = false,
                Proxy = null,
                UseCookies = false,
                AllowAutoRedirect = true,
                AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
            };
            _directClient = new HttpClient(handler)
            {
                Timeout = TimeSpan.FromSeconds(7)
            };
            _directClient.DefaultRequestHeaders.UserAgent.ParseAdd("Mozilla/5.0 (Windows NT 10.0; Win64; x64)");
        }

        // MARK: - Helpers

        private string RandomV()
        {
            lock (_rngLock) return _rng.Next(500, 10500).ToString(CultureInfo.InvariantCulture);
        }

        private string RandomDigits()
        {
            lock (_rngLock) return _rng.Next(100000, 999999).ToString(CultureInfo.InvariantCulture);
        }

        public static string EncodeURIComponent(string value)
        {
            if (string.IsNullOrEmpty(value)) return "";
            var bytes = Encoding.UTF8.GetBytes(value);
            var sb = new StringBuilder(bytes.Length * 2);
            foreach (byte b in bytes)
            {
                bool unescaped =
                    (b >= 'A' && b <= 'Z') ||
                    (b >= 'a' && b <= 'z') ||
                    (b >= '0' && b <= '9') ||
                    b == '-' || b == '_' || b == '.' || b == '!' || b == '~' || b == '*' || b == '\'' || b == '(' || b == ')';
                if (unescaped) sb.Append((char)b);
                else sb.Append('%').Append(b.ToString("X2"));
            }
            return sb.ToString();
        }

        private static string BuildQuery(params (string Key, string Val)[] pairs)
        {
            return string.Join("&", pairs.Select(p => $"{EncodeURIComponent(p.Key)}={EncodeURIComponent(p.Val ?? "")}"));
        }

        public static string DecodePortalText(byte[] data)
        {
            if (data == null || data.Length == 0) return "";
            try
            {
                var strictUtf8 = new UTF8Encoding(false, true);
                return strictUtf8.GetString(data);
            }
            catch
            {
                try
                {
                    return Encoding.GetEncoding(54936).GetString(data); // GB18030
                }
                catch
                {
                    return Encoding.GetEncoding("ISO-8859-1").GetString(data);
                }
            }
        }

        public static Dictionary<string, object> ParseJsonp(byte[] data)
        {
            var raw = DecodePortalText(data).Trim();
            var serializer = new JavaScriptSerializer();
            int open = raw.IndexOf('(');
            int close = raw.LastIndexOf(')');
            if (open >= 0 && close > open)
            {
                var inner = raw.Substring(open + 1, close - open - 1);
                var obj = serializer.Deserialize<Dictionary<string, object>>(inner);
                if (obj != null) return obj;
            }
            var direct = serializer.Deserialize<Dictionary<string, object>>(raw);
            if (direct != null) return direct;
            throw new InvalidOperationException("响应非 JSON/JSONP 格式");
        }

        public static string IpToUInt32String(string ip)
        {
            if (string.IsNullOrWhiteSpace(ip)) return "0";
            var parts = ip.Trim().Split('.');
            if (parts.Length != 4) return "0";
            if (uint.TryParse(parts[0], out uint a) &&
                uint.TryParse(parts[1], out uint b) &&
                uint.TryParse(parts[2], out uint c) &&
                uint.TryParse(parts[3], out uint d))
            {
                uint val = (a << 24) | (b << 16) | (c << 8) | d;
                return val.ToString(CultureInfo.InvariantCulture);
            }
            return "0";
        }

        public static bool IsValidIPv4(string ip)
        {
            if (string.IsNullOrWhiteSpace(ip)) return false;
            var t = ip.Trim();
            if (t == "0.0.0.0" || t == "000.000.000.000") return false;
            var parts = t.Split('.');
            if (parts.Length != 4) return false;
            return parts.All(p => int.TryParse(p, out int n) && n >= 0 && n <= 255);
        }

        public static string GetLocalCampusIPv4()
        {
            string preferred172 = "";
            string preferred10 = "";
            string fallback = "";
            try
            {
                foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
                {
                    if (ni.OperationalStatus != OperationalStatus.Up) continue;
                    if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback ||
                        ni.NetworkInterfaceType == NetworkInterfaceType.Tunnel) continue;

                    var props = ni.GetIPProperties();
                    foreach (var ua in props.UnicastAddresses)
                    {
                        if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                        var ip = ua.Address.ToString();
                        if (ip.StartsWith("169.254.") || ip.StartsWith("127.")) continue;
                        if (ip.StartsWith("172.") && string.IsNullOrEmpty(preferred172)) preferred172 = ip;
                        else if (ip.StartsWith("10.") && string.IsNullOrEmpty(preferred10)) preferred10 = ip;
                        else if (string.IsNullOrEmpty(fallback)) fallback = ip;
                    }
                }
            }
            catch { }
            return !string.IsNullOrEmpty(preferred172) ? preferred172
                : (!string.IsNullOrEmpty(preferred10) ? preferred10 : fallback);
        }

        public static string GetCurrentWiFiSsid()
        {
            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = "netsh",
                    Arguments = "wlan show interfaces",
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                    CreateNoWindow = true,
                    StandardOutputEncoding = Encoding.UTF8
                };
                using (var proc = Process.Start(psi))
                {
                    if (proc == null) return null;
                    string output = proc.StandardOutput.ReadToEnd();
                    proc.WaitForExit(1500);
                    foreach (var line in output.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
                    {
                        var trimmed = line.Trim();
                        if (trimmed.StartsWith("SSID", StringComparison.OrdinalIgnoreCase) &&
                            !trimmed.StartsWith("BSSID", StringComparison.OrdinalIgnoreCase))
                        {
                            int idx = trimmed.IndexOf(':');
                            if (idx > 0)
                            {
                                var ssid = trimmed.Substring(idx + 1).Trim();
                                if (!string.IsNullOrEmpty(ssid)) return ssid;
                            }
                        }
                    }
                }
            }
            catch { }
            return null;
        }

        private static string GetStr(Dictionary<string, object> dict, string key) =>
            dict != null && dict.TryGetValue(key, out var v) && v != null ? Convert.ToString(v, CultureInfo.InvariantCulture).Trim() : "";

        private static int GetInt(Dictionary<string, object> dict, string key) =>
            int.TryParse(GetStr(dict, key), NumberStyles.Any, CultureInfo.InvariantCulture, out int n) ? n : 0;

        private static double GetDouble(Dictionary<string, object> dict, string key) =>
            double.TryParse(GetStr(dict, key), NumberStyles.Any, CultureInfo.InvariantCulture, out double d) ? d : 0;

        private static string NormalizedUrl(string raw)
        {
            var t = (raw ?? "").Trim();
            return t.Contains("://") ? t : "http://" + t;
        }

        private async Task<(byte[] Data, HttpResponseMessage Response)> SendAsync(HttpRequestMessage req)
        {
            req.Headers.TryAddWithoutValidation("Cache-Control", "no-cache");
            req.Headers.TryAddWithoutValidation("Pragma", "no-cache");
            try
            {
                var resp = await _directClient.SendAsync(req).ConfigureAwait(false);
                var data = await resp.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
                return (data, resp);
            }
            catch (Exception ex) when (ex is HttpRequestException || ex is TaskCanceledException)
            {
                throw new PortalUnreachableException("认证服务器不可达", ex);
            }
        }

        private async Task<Dictionary<string, object>> FetchJsonpAsync(string url)
        {
            using (var req = new HttpRequestMessage(HttpMethod.Get, url))
            {
                var (data, resp) = await SendAsync(req).ConfigureAwait(false);
                using (resp)
                {
                    if (!resp.IsSuccessStatusCode)
                        throw new InvalidOperationException($"HTTP {(int)resp.StatusCode}");
                    return ParseJsonp(data);
                }
            }
        }

        // MARK: - Direct Internet Probe & Portal Auto-Detection

        public async Task<bool> ProbeDirectInternetAsync()
        {
            string[] probes =
            {
                "http://connect.rom.miui.com/generate_204",
                "http://captive.apple.com/hotspot-detect.html"
            };
            foreach (var url in probes)
            {
                try
                {
                    using (var req = new HttpRequestMessage(HttpMethod.Get, url))
                    {
                        var (data, resp) = await SendAsync(req).ConfigureAwait(false);
                        using (resp)
                        {
                            if ((int)resp.StatusCode == 204) return true;
                            if ((int)resp.StatusCode == 200 && DecodePortalText(data).Contains("Success")) return true;
                        }
                    }
                }
                catch { }
            }
            return false;
        }

        public async Task<DetectedPortal> DetectCurrentPortalAsync()
        {
            try
            {
                using (var req = new HttpRequestMessage(HttpMethod.Get, "http://captive.apple.com/hotspot-detect.html"))
                {
                    var (data, resp) = await SendAsync(req).ConfigureAwait(false);
                    using (resp)
                    {
                        var finalUrl = resp.RequestMessage?.RequestUri?.AbsoluteUri ?? "";
                        var body = DecodePortalText(data);
                        if (!string.IsNullOrEmpty(finalUrl) && !finalUrl.Contains("captive.apple.com"))
                        {
                            return ClassifyPortal(finalUrl, resp.Headers.Server?.ToString() ?? "", body);
                        }
                        if (!body.Contains("Success"))
                        {
                            var redir = ExtractRedirectUrl(body);
                            if (!string.IsNullOrEmpty(redir))
                            {
                                try
                                {
                                    using (var rReq = new HttpRequestMessage(HttpMethod.Get, redir))
                                    {
                                        var (rData, rResp) = await SendAsync(rReq).ConfigureAwait(false);
                                        using (rResp)
                                        {
                                            return ClassifyPortal(
                                                rResp.RequestMessage?.RequestUri?.AbsoluteUri ?? redir,
                                                rResp.Headers.Server?.ToString() ?? "",
                                                DecodePortalText(rData)
                                            );
                                        }
                                    }
                                }
                                catch
                                {
                                    return ClassifyPortal(redir, "", body);
                                }
                            }
                        }
                    }
                }
            }
            catch { }

            string[] commonTargets = { "http://172.30.255.42/", "http://172.30.255.2/" };
            foreach (var target in commonTargets)
            {
                try
                {
                    using (var req = new HttpRequestMessage(HttpMethod.Get, target))
                    {
                        var (data, resp) = await SendAsync(req).ConfigureAwait(false);
                        using (resp)
                        {
                            var found = ClassifyPortal(
                                resp.RequestMessage?.RequestUri?.AbsoluteUri ?? target,
                                resp.Headers.Server?.ToString() ?? "",
                                DecodePortalText(data)
                            );
                            if (found != null) return found;
                        }
                    }
                }
                catch { }
            }
            return null;
        }

        private static string ExtractRedirectUrl(string html)
        {
            string[] patterns =
            {
                @"location\.href\s*=\s*['""](https?://[^'""]+)['""]",
                @"window\.location\s*=\s*['""](https?://[^'""]+)['""]",
                @"URL=(https?://[^""'>\s]+)"
            };
            foreach (var pat in patterns)
            {
                var m = Regex.Match(html, pat, RegexOptions.IgnoreCase);
                if (m.Success) return m.Groups[1].Value;
            }
            return null;
        }

        private static DetectedPortal ClassifyPortal(string urlString, string serverHeader, string body)
        {
            if (!Uri.TryCreate(NormalizedUrl(urlString), UriKind.Absolute, out var uri) || string.IsNullOrEmpty(uri.Host))
                return null;

            string origin = uri.IsDefaultPort ? $"{uri.Scheme}://{uri.Host}" : $"{uri.Scheme}://{uri.Host}:{uri.Port}";
            string lowerUrl = urlString.ToLowerInvariant();
            string lowerBody = (body ?? "").ToLowerInvariant();
            string lowerSrv = (serverHeader ?? "").ToLowerInvariant();

            if (lowerUrl.Contains("srun_portal") || lowerBody.Contains("srun_portal") || lowerBody.Contains("get_challenge"))
            {
                var m = Regex.Match(urlString, @"[?&]ac_id=([^&]+)", RegexOptions.IgnoreCase);
                string acId = m.Success ? m.Groups[1].Value : "1";
                return new DetectedPortal
                {
                    PortalURL = origin,
                    ProtocolType = PortalProtocolIds.Srun,
                    EportalPort = 801,
                    SrunAcId = acId,
                    Summary = $"已识别当前网络登录地址（{origin}）"
                };
            }

            if (lowerUrl.Contains("eportal/index.jsp") || lowerBody.Contains("interface.do") || lowerBody.Contains("ruijie"))
            {
                return new DetectedPortal
                {
                    PortalURL = origin,
                    ProtocolType = PortalProtocolIds.Ruijie,
                    EportalPort = 80,
                    Summary = $"已识别当前网络登录地址（{origin}）"
                };
            }

            if (lowerSrv.Contains("drcom") || lowerBody.Contains("dr.com") || lowerBody.Contains("a41.js") || lowerBody.Contains("eportal"))
            {
                bool isEportal = lowerBody.Contains("a41.js") || lowerBody.Contains("eportal") || lowerBody.Contains("801");
                return new DetectedPortal
                {
                    PortalURL = origin,
                    ProtocolType = isEportal ? PortalProtocolIds.DrcomEportal : PortalProtocolIds.DrcomLegacyPost,
                    EportalPort = 801,
                    Summary = $"已识别当前网络登录地址（{origin}）"
                };
            }

            return new DetectedPortal
            {
                PortalURL = urlString,
                ProtocolType = PortalProtocolIds.CustomHttp,
                Summary = $"发现认证网址 {origin}"
            };
        }

        // MARK: - Automatic Protocol Resolution

        public async Task<string> ResolveProtocolAsync(NetworkProfile profile)
        {
            if (profile.protocolType != PortalProtocolIds.Auto && !string.IsNullOrEmpty(profile.protocolType))
                return profile.protocolType;

            var origin = profile.BaseOrigin;
            if (_resolvedProtocolCache.TryGetValue(origin, out var cached))
                return cached;

            try
            {
                await FetchJsonpAsync($"{origin}/drcom/chkstatus?callback=dr1002&jsVersion={JsVersion}&v={RandomV()}&lang=zh").ConfigureAwait(false);
                _resolvedProtocolCache[origin] = PortalProtocolIds.DrcomEportal;
                return PortalProtocolIds.DrcomEportal;
            }
            catch { }

            try
            {
                var ts = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds().ToString(CultureInfo.InvariantCulture);
                var json = await FetchJsonpAsync($"{origin}/cgi-bin/rad_user_info?callback=jQuery1124_{ts}&_={ts}").ConfigureAwait(false);
                if (json.ContainsKey("error"))
                {
                    _resolvedProtocolCache[origin] = PortalProtocolIds.Srun;
                    return PortalProtocolIds.Srun;
                }
            }
            catch { }

            try
            {
                using (var req = new HttpRequestMessage(HttpMethod.Get, $"{origin}/eportal/InterFace.do?method=getOnlineUserInfo"))
                {
                    var (data, resp) = await SendAsync(req).ConfigureAwait(false);
                    using (resp)
                    {
                        if (resp.IsSuccessStatusCode)
                        {
                            var json = ParseJsonp(data);
                            if (json.ContainsKey("result"))
                            {
                                _resolvedProtocolCache[origin] = PortalProtocolIds.Ruijie;
                                return PortalProtocolIds.Ruijie;
                            }
                        }
                    }
                }
            }
            catch { }

            return PortalProtocolIds.DrcomEportal;
        }

        // MARK: - Unified API

        public async Task<PortalStatus> CheckStatusAsync(NetworkProfile profile)
        {
            var effective = await ResolveProtocolAsync(profile).ConfigureAwait(false);
            switch (effective)
            {
                case PortalProtocolIds.Srun: return await CheckSrunStatusAsync(profile).ConfigureAwait(false);
                case PortalProtocolIds.Ruijie: return await CheckRuijieStatusAsync(profile).ConfigureAwait(false);
                case PortalProtocolIds.DrcomLegacyPost: return await CheckLegacyDrcomStatusAsync(profile).ConfigureAwait(false);
                case PortalProtocolIds.CustomHttp: return await CheckCustomStatusAsync(profile).ConfigureAwait(false);
                default: return await CheckEportalStatusAsync(profile).ConfigureAwait(false);
            }
        }

        public async Task<LoginOutcome> LoginAsync(NetworkProfile profile, string username, string password, PortalStatus status)
        {
            var effective = await ResolveProtocolAsync(profile).ConfigureAwait(false);
            switch (effective)
            {
                case PortalProtocolIds.Srun: return await LoginSrunAsync(profile, username, password, status).ConfigureAwait(false);
                case PortalProtocolIds.Ruijie: return await LoginRuijieAsync(profile, username, password).ConfigureAwait(false);
                case PortalProtocolIds.DrcomLegacyPost: return await LoginLegacyDrcomAsync(profile, username, password).ConfigureAwait(false);
                case PortalProtocolIds.CustomHttp: return await LoginCustomAsync(profile, username, password, status).ConfigureAwait(false);
                default: return await LoginEportalAsync(profile, username, password, status).ConfigureAwait(false);
            }
        }

        public async Task<LogoutOutcome> LogoutAsync(NetworkProfile profile, string account, PortalStatus status, bool unbindMac = true)
        {
            var effective = await ResolveProtocolAsync(profile).ConfigureAwait(false);
            switch (effective)
            {
                case PortalProtocolIds.Srun: return await LogoutSrunAsync(profile, account, status).ConfigureAwait(false);
                case PortalProtocolIds.Ruijie: return await LogoutRuijieAsync(profile).ConfigureAwait(false);
                case PortalProtocolIds.DrcomLegacyPost: return await LogoutLegacyDrcomAsync(profile).ConfigureAwait(false);
                case PortalProtocolIds.CustomHttp: return await LogoutCustomAsync(profile, status).ConfigureAwait(false);
                default: return await LogoutEportalAsync(profile, account, status, unbindMac).ConfigureAwait(false);
            }
        }

        // MARK: - Protocol 1: Dr.COM ePortal

        private async Task<PortalStatus> CheckEportalStatusAsync(NetworkProfile profile)
        {
            var q = BuildQuery(("callback", "dr1002"), ("jsVersion", JsVersion), ("v", RandomV()), ("lang", "zh"));
            var json = await FetchJsonpAsync($"{profile.BaseOrigin}/drcom/chkstatus?{q}").ConfigureAwait(false);
            string ip = new[] { GetStr(json, "v46ip"), GetStr(json, "ss5"), GetStr(json, "v4ip"), GetLocalCampusIPv4() }
                .FirstOrDefault(IsValidIPv4) ?? "";
            string mac = new[] { GetStr(json, "ss4"), GetStr(json, "olmac") }
                .Select(m => m.Replace(":", "").Replace("-", ""))
                .FirstOrDefault(m => !string.IsNullOrEmpty(m) && m != "000000000000" && m != "111111111111") ?? "000000000000";

            return new PortalStatus
            {
                IsOnline = GetInt(json, "result") == 1,
                Ip = ip,
                Mac = mac,
                Uid = GetStr(json, "uid"),
                Name = GetStr(json, "NID"),
                StartTime = GetStr(json, "stime"),
                UsedMinutes = GetInt(json, "time"),
                UsedFlowKB = GetDouble(json, "flow")
            };
        }

        private async Task<LoginOutcome> LoginEportalAsync(NetworkProfile profile, string username, string password, PortalStatus status)
        {
            var ep = profile.ParseEndpoint();
            var finalIp = (status != null && IsValidIPv4(status.Ip)) ? status.Ip : GetLocalCampusIPv4();
            if (!IsValidIPv4(finalIp))
                return new LoginOutcome { Success = false, Message = "未能获取本机内网 IP 地址" };

            var cleanUser = (username ?? "").Trim();
            var suffix = profile.accountSuffix ?? "";
            var prefix = profile.accountPrefix ?? "";
            var withSuffix = (!string.IsNullOrEmpty(suffix) && !cleanUser.EndsWith(suffix, StringComparison.Ordinal))
                ? cleanUser + suffix : cleanUser;
            var fullAccount = (!string.IsNullOrEmpty(prefix) && !withSuffix.StartsWith(prefix, StringComparison.Ordinal))
                ? prefix + withSuffix : withSuffix;
            var cleanMac = (status != null && !string.IsNullOrEmpty(status.Mac) ? status.Mac : "000000000000")
                .Replace(":", "").Replace("-", "");

            var q = BuildQuery(
                ("callback", "dr1003"),
                ("login_method", "1"),
                ("user_account", fullAccount),
                ("user_password", password),
                ("wlan_user_ip", finalIp),
                ("wlan_user_ipv6", ""),
                ("wlan_user_mac", cleanMac),
                ("wlan_ac_ip", ""),
                ("wlan_ac_name", ""),
                ("jsVersion", JsVersion),
                ("terminal_type", "1"),
                ("lang", "zh"),
                ("v", RandomV())
            );

            int apiPort = profile.eportalPort > 0 ? profile.eportalPort : 801;
            var json = await FetchJsonpAsync($"{ep.Scheme}://{ep.Host}:{apiPort}/eportal/portal/login?{q}").ConfigureAwait(false);
            var resStr = GetStr(json, "result").ToLowerInvariant();
            int retCode = GetInt(json, "ret_code");
            var msg = GetStr(json, "msg");

            if (resStr == "1" || resStr == "ok")
                return new LoginOutcome { Success = true, Message = string.IsNullOrEmpty(msg) ? "校园网登录成功" : msg };
            if (retCode == 2)
                return new LoginOutcome { Success = true, AlreadyOnline = true, Message = "设备已经在线" };

            var humanMsg = DescribeEportalError(retCode, msg);
            return new LoginOutcome { Success = false, CredentialError = IsCredentialError(humanMsg), Message = humanMsg };
        }

        private async Task<LogoutOutcome> LogoutEportalAsync(NetworkProfile profile, string account, PortalStatus status, bool unbindMac)
        {
            var ep = profile.ParseEndpoint();
            int apiPort = profile.eportalPort > 0 ? profile.eportalPort : 801;
            var finalIp = (status != null && IsValidIPv4(status.Ip)) ? status.Ip : GetLocalCampusIPv4();
            var cleanMac = (status != null && !string.IsNullOrEmpty(status.Mac) ? status.Mac : "000000000000")
                .Replace(":", "").Replace("-", "");

            if (unbindMac && !string.IsNullOrEmpty(account) && IsValidIPv4(finalIp))
            {
                try
                {
                    var uq = BuildQuery(
                        ("callback", "dr1004"),
                        ("user_account", account),
                        ("wlan_user_mac", cleanMac.ToUpperInvariant()),
                        ("wlan_user_ip", IpToUInt32String(finalIp)),
                        ("jsVersion", JsVersion),
                        ("v", RandomV()),
                        ("lang", "zh")
                    );
                    var ujson = await FetchJsonpAsync($"{ep.Scheme}://{ep.Host}:{apiPort}/eportal/portal/mac/unbind?{uq}").ConfigureAwait(false);
                    var r = GetStr(ujson, "result").ToLowerInvariant();
                    if (r == "1" || r == "ok")
                        return new LogoutOutcome { Success = true, Message = "已断开连接并解绑设备" };
                }
                catch { }
            }

            var lq = BuildQuery(
                ("callback", "dr1005"),
                ("login_method", "1"),
                ("user_account", "drcom"),
                ("user_password", "123"),
                ("ac_logout", "0"),
                ("register_mode", "1"),
                ("wlan_user_ip", finalIp),
                ("wlan_user_ipv6", ""),
                ("wlan_vlan_id", "1"),
                ("wlan_user_mac", cleanMac),
                ("wlan_ac_ip", ""),
                ("wlan_ac_name", ""),
                ("jsVersion", JsVersion),
                ("v", RandomV()),
                ("lang", "zh")
            );
            var json = await FetchJsonpAsync($"{ep.Scheme}://{ep.Host}:{apiPort}/eportal/portal/logout?{lq}").ConfigureAwait(false);
            var res = GetStr(json, "result").ToLowerInvariant();
            bool ok = res == "1" || res == "ok";
            var msg = GetStr(json, "msg");
            return new LogoutOutcome { Success = ok, Message = string.IsNullOrEmpty(msg) ? (ok ? "已断开校园网" : "断开失败") : msg };
        }

        // MARK: - Protocol 2: 深澜 Srun

        private const string SrunAlphabet = "LVoJPiCN2R8G90yg+hmFHuacZ1OWMnrsSTXkYpUq/3dlbfKwv6xztjI7DeBE45QA";

        public static string SrunBase64(byte[] bytes)
        {
            if (bytes == null || bytes.Length == 0) return "";
            var sb = new StringBuilder((bytes.Length + 2) / 3 * 4);
            for (int i = 0; i < bytes.Length; i += 3)
            {
                int b0 = bytes[i];
                bool has1 = i + 1 < bytes.Length;
                bool has2 = i + 2 < bytes.Length;
                int b1 = has1 ? bytes[i + 1] : 0;
                int b2 = has2 ? bytes[i + 2] : 0;
                int triple = (b0 << 16) | (b1 << 8) | b2;
                sb.Append(SrunAlphabet[(triple >> 18) & 0x3F]);
                sb.Append(SrunAlphabet[(triple >> 12) & 0x3F]);
                sb.Append(has1 ? SrunAlphabet[(triple >> 6) & 0x3F] : '=');
                sb.Append(has2 ? SrunAlphabet[triple & 0x3F] : '=');
            }
            return sb.ToString();
        }

        public static byte[] SrunXEncode(string str, string key)
        {
            var msgBytes = Encoding.UTF8.GetBytes(str ?? "");
            if (msgBytes.Length == 0) return Array.Empty<byte>();

            List<uint> Pack(byte[] bytes, bool appendLen)
            {
                var list = new List<uint>();
                for (int i = 0; i < bytes.Length; i += 4)
                {
                    uint b0 = bytes[i];
                    uint b1 = (i + 1 < bytes.Length) ? ((uint)bytes[i + 1] << 8) : 0;
                    uint b2 = (i + 2 < bytes.Length) ? ((uint)bytes[i + 2] << 16) : 0;
                    uint b3 = (i + 3 < bytes.Length) ? ((uint)bytes[i + 3] << 24) : 0;
                    list.Add(b0 | b1 | b2 | b3);
                }
                if (appendLen) list.Add((uint)bytes.Length);
                return list;
            }

            var v = Pack(msgBytes, true);
            var k = Pack(Encoding.UTF8.GetBytes(key ?? ""), false);
            while (k.Count < 4) k.Add(0);

            int n = v.Count - 1;
            uint z = v[n];
            uint y = v[0];
            uint c = 0x86014019u | 0x183639A0u;
            int q = 6 + 52 / (n + 1);
            uint d = 0;

            unchecked
            {
                for (int round = 0; round < q; round++)
                {
                    d += c;
                    int e = (int)((d >> 2) & 3);
                    for (int p = 0; p < n; p++)
                    {
                        y = v[p + 1];
                        uint m = ((z >> 5) ^ (y << 2)) + (((y >> 3) ^ (z << 4)) ^ (d ^ y)) + (k[(p & 3) ^ e] ^ z);
                        v[p] += m;
                        z = v[p];
                    }
                    y = v[0];
                    uint mLast = ((z >> 5) ^ (y << 2)) + (((y >> 3) ^ (z << 4)) ^ (d ^ y)) + (k[(n & 3) ^ e] ^ z);
                    v[n] += mLast;
                    z = v[n];
                }
            }

            var outBytes = new byte[v.Count * 4];
            for (int i = 0; i < v.Count; i++)
            {
                outBytes[i * 4] = (byte)(v[i] & 0xFF);
                outBytes[i * 4 + 1] = (byte)((v[i] >> 8) & 0xFF);
                outBytes[i * 4 + 2] = (byte)((v[i] >> 16) & 0xFF);
                outBytes[i * 4 + 3] = (byte)((v[i] >> 24) & 0xFF);
            }
            return outBytes;
        }

        public static string SrunHmacMd5(string password, string token)
        {
            using (var hmac = new HMACMD5(Encoding.UTF8.GetBytes(token ?? "")))
            {
                var hash = hmac.ComputeHash(Encoding.UTF8.GetBytes(password ?? ""));
                return BitConverter.ToString(hash).Replace("-", "").ToLowerInvariant();
            }
        }

        public static string SrunSha1(string input)
        {
            using (var sha = SHA1.Create())
            {
                var hash = sha.ComputeHash(Encoding.UTF8.GetBytes(input ?? ""));
                return BitConverter.ToString(hash).Replace("-", "").ToLowerInvariant();
            }
        }

        private static string EscapeJson(string s) => (s ?? "").Replace("\\", "\\\\").Replace("\"", "\\\"");

        private async Task<PortalStatus> CheckSrunStatusAsync(NetworkProfile profile)
        {
            var ts = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds().ToString(CultureInfo.InvariantCulture);
            var cb = $"jQuery11240{RandomDigits()}_{ts}";
            var json = await FetchJsonpAsync($"{profile.BaseOrigin}/cgi-bin/rad_user_info?{BuildQuery(("callback", cb), ("_", ts))}").ConfigureAwait(false);
            string ip = new[] { GetStr(json, "online_ip"), GetStr(json, "client_ip"), GetLocalCampusIPv4() }
                .FirstOrDefault(IsValidIPv4) ?? "";

            return new PortalStatus
            {
                IsOnline = GetStr(json, "error").Equals("ok", StringComparison.OrdinalIgnoreCase),
                Ip = ip,
                Mac = GetStr(json, "user_mac").Replace(":", ""),
                Uid = GetStr(json, "user_name"),
                Name = GetStr(json, "real_name"),
                UsedMinutes = GetInt(json, "sum_seconds") / 60,
                UsedFlowKB = GetDouble(json, "sum_bytes") / 1024.0
            };
        }

        private async Task<LoginOutcome> LoginSrunAsync(NetworkProfile profile, string username, string password, PortalStatus status)
        {
            var fullUser = (username ?? "").Trim() + (profile.accountSuffix ?? "");
            var acId = string.IsNullOrWhiteSpace(profile.srunAcId) ? "1" : profile.srunAcId.Trim();
            var initIp = (status != null && IsValidIPv4(status.Ip)) ? status.Ip : "";
            var ts = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds().ToString(CultureInfo.InvariantCulture);

            var chJson = await FetchJsonpAsync(
                $"{profile.BaseOrigin}/cgi-bin/get_challenge?{BuildQuery(("callback", $"jQuery11240{RandomDigits()}_{ts}"), ("username", fullUser), ("ip", initIp), ("_", ts))}"
            ).ConfigureAwait(false);

            var token = GetStr(chJson, "challenge");
            var ip = new[] { GetStr(chJson, "client_ip"), initIp, GetLocalCampusIPv4() }.FirstOrDefault(IsValidIPv4) ?? "";
            if (string.IsNullOrEmpty(token))
                return new LoginOutcome { Success = false, Message = "未获取到认证令牌，请重试" };

            var infoJson = $"{{\"username\":\"{EscapeJson(fullUser)}\",\"password\":\"{EscapeJson(password)}\",\"ip\":\"{ip}\",\"acid\":\"{acId}\",\"enc_ver\":\"srun_bx1\"}}";
            var info = "{SRBX1}" + SrunBase64(SrunXEncode(infoJson, token));
            var hmd5 = SrunHmacMd5(password, token);
            var chkstr = $"{token}{fullUser}{token}{hmd5}{token}{acId}{token}{ip}{token}200{token}1{token}{info}";
            var chksum = SrunSha1(chkstr);

            var q = BuildQuery(
                ("callback", $"jQuery11240{RandomDigits()}_{ts}"),
                ("action", "login"),
                ("username", fullUser),
                ("password", "{MD5}" + hmd5),
                ("os", "Windows 10"),
                ("name", "Windows"),
                ("double_stack", "0"),
                ("chksum", chksum),
                ("info", info),
                ("ac_id", acId),
                ("ip", ip),
                ("n", "200"),
                ("type", "1"),
                ("_", ts)
            );
            var resJson = await FetchJsonpAsync($"{profile.BaseOrigin}/cgi-bin/srun_portal?{q}").ConfigureAwait(false);
            var err = GetStr(resJson, "error").ToLowerInvariant();
            var sucMsg = GetStr(resJson, "suc_msg");
            var errMsg = GetStr(resJson, "error_msg");
            var resText = GetStr(resJson, "res").ToLowerInvariant();

            if (err == "ok" || resText == "ok" || sucMsg.Contains("login_ok"))
                return new LoginOutcome { Success = true, Message = "校园网登录成功" };

            var msg = !string.IsNullOrEmpty(errMsg) ? errMsg : (!string.IsNullOrEmpty(err) ? err : "校园网认证失败");
            return new LoginOutcome { Success = false, CredentialError = IsCredentialError(msg), Message = msg };
        }

        private async Task<LogoutOutcome> LogoutSrunAsync(NetworkProfile profile, string account, PortalStatus status)
        {
            var acId = string.IsNullOrWhiteSpace(profile.srunAcId) ? "1" : profile.srunAcId.Trim();
            var ip = (status != null && IsValidIPv4(status.Ip)) ? status.Ip : GetLocalCampusIPv4();
            var ts = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds().ToString(CultureInfo.InvariantCulture);
            var q = BuildQuery(
                ("callback", $"jQuery11240{RandomDigits()}_{ts}"),
                ("action", "logout"),
                ("username", account ?? ""),
                ("ip", ip),
                ("ac_id", acId),
                ("_", ts)
            );
            var json = await FetchJsonpAsync($"{profile.BaseOrigin}/cgi-bin/srun_portal?{q}").ConfigureAwait(false);
            bool ok = GetStr(json, "error").Equals("ok", StringComparison.OrdinalIgnoreCase) ||
                      GetStr(json, "res").Equals("ok", StringComparison.OrdinalIgnoreCase);
            return new LogoutOutcome { Success = ok, Message = ok ? "已断开校园网" : (GetStr(json, "error_msg") is var m && !string.IsNullOrEmpty(m) ? m : "断开失败") };
        }

        // MARK: - Protocol 3: 锐捷 Ruijie

        private async Task<PortalStatus> CheckRuijieStatusAsync(NetworkProfile profile)
        {
            using (var req = new HttpRequestMessage(HttpMethod.Get, $"{profile.BaseOrigin}/eportal/InterFace.do?method=getOnlineUserInfo"))
            {
                var (data, resp) = await SendAsync(req).ConfigureAwait(false);
                using (resp)
                {
                    var json = ParseJsonp(data);
                    bool online = GetStr(json, "result").Equals("success", StringComparison.OrdinalIgnoreCase);
                    var ip = new[] { GetStr(json, "userIp"), GetLocalCampusIPv4() }.FirstOrDefault(IsValidIPv4) ?? "";
                    return new PortalStatus
                    {
                        IsOnline = online,
                        Ip = ip,
                        Mac = GetStr(json, "userMac").Replace(":", ""),
                        Uid = GetStr(json, "userId"),
                        Name = GetStr(json, "userName")
                    };
                }
            }
        }

        private async Task<LoginOutcome> LoginRuijieAsync(NetworkProfile profile, string username, string password)
        {
            string queryString = "";
            try
            {
                using (var probe = new HttpRequestMessage(HttpMethod.Get, "http://captive.apple.com/hotspot-detect.html"))
                {
                    var (pData, pResp) = await SendAsync(probe).ConfigureAwait(false);
                    using (pResp)
                    {
                        var pUrl = pResp.RequestMessage?.RequestUri?.AbsoluteUri ?? ExtractRedirectUrl(DecodePortalText(pData)) ?? "";
                        int qIdx = pUrl.IndexOf('?');
                        if (qIdx >= 0) queryString = pUrl.Substring(qIdx + 1);
                    }
                }
            }
            catch { }

            var body = BuildQuery(
                ("userId", (username ?? "").Trim() + (profile.accountSuffix ?? "")),
                ("password", password ?? ""),
                ("service", profile.ruijieService ?? ""),
                ("queryString", queryString),
                ("operatorPwd", ""),
                ("operatorUserId", ""),
                ("validcode", ""),
                ("passwordEncrypt", "false")
            );
            using (var req = new HttpRequestMessage(HttpMethod.Post, $"{profile.BaseOrigin}/eportal/InterFace.do?method=login"))
            {
                req.Content = new StringContent(body, Encoding.UTF8, "application/x-www-form-urlencoded");
                var (data, resp) = await SendAsync(req).ConfigureAwait(false);
                using (resp)
                {
                    var json = ParseJsonp(data);
                    bool ok = GetStr(json, "result").Equals("success", StringComparison.OrdinalIgnoreCase);
                    var msg = GetStr(json, "message");
                    if (ok) return new LoginOutcome { Success = true, Message = string.IsNullOrEmpty(msg) ? "校园网登录成功" : msg };
                    var finalMsg = string.IsNullOrEmpty(msg) ? "校园网认证失败" : msg;
                    return new LoginOutcome { Success = false, CredentialError = IsCredentialError(finalMsg), Message = finalMsg };
                }
            }
        }

        private async Task<LogoutOutcome> LogoutRuijieAsync(NetworkProfile profile)
        {
            using (var req = new HttpRequestMessage(HttpMethod.Get, $"{profile.BaseOrigin}/eportal/InterFace.do?method=logout"))
            {
                var (data, resp) = await SendAsync(req).ConfigureAwait(false);
                using (resp)
                {
                    var json = ParseJsonp(data);
                    bool ok = GetStr(json, "result").Equals("success", StringComparison.OrdinalIgnoreCase);
                    return new LogoutOutcome { Success = ok, Message = ok ? "已断开校园网" : "断开失败" };
                }
            }
        }

        // MARK: - Protocol 4: Legacy Dr.COM POST

        private static string ExtractJsField(string html, string key)
        {
            var m = Regex.Match(html, $@"{key}\s*=\s*'([^']*)'");
            return m.Success ? m.Groups[1].Value.Trim() : "";
        }

        private async Task<PortalStatus> CheckLegacyDrcomStatusAsync(NetworkProfile profile)
        {
            using (var req = new HttpRequestMessage(HttpMethod.Get, NormalizedUrl(profile.portalURL)))
            {
                var (data, resp) = await SendAsync(req).ConfigureAwait(false);
                using (resp)
                {
                    var html = DecodePortalText(data);
                    bool online = html.Contains("Dr.COMWebLoginID_1.htm") ||
                                  html.Contains("Dr.COMWebLoginID_3.htm") ||
                                  (html.Contains("注销") && !html.Contains("type=\"password\"") && !html.Contains("type='password'"));
                    var ip = new[] { ExtractJsField(html, "v4ip"), ExtractJsField(html, "v46ip"), GetLocalCampusIPv4() }
                        .FirstOrDefault(IsValidIPv4) ?? "";
                    var mac = ExtractJsField(html, "olmac");
                    int.TryParse(ExtractJsField(html, "time"), out int mins);
                    double.TryParse(ExtractJsField(html, "flow"), NumberStyles.Any, CultureInfo.InvariantCulture, out double flow);

                    return new PortalStatus
                    {
                        IsOnline = online,
                        Ip = ip,
                        Mac = string.IsNullOrEmpty(mac) ? "000000000000" : mac,
                        Uid = ExtractJsField(html, "uid"),
                        Name = ExtractJsField(html, "NID"),
                        StartTime = ExtractJsField(html, "stime"),
                        UsedMinutes = mins,
                        UsedFlowKB = flow
                    };
                }
            }
        }

        private async Task<LoginOutcome> LoginLegacyDrcomAsync(NetworkProfile profile, string username, string password)
        {
            var body = BuildQuery(
                ("DDDDD", (username ?? "").Trim() + (profile.accountSuffix ?? "")),
                ("upass", password ?? ""),
                ("0MKKey", "123456"),
                ("R1", "0"), ("R2", ""), ("R3", "0"), ("R6", "0"), ("para", "00")
            );
            using (var req = new HttpRequestMessage(HttpMethod.Post, NormalizedUrl(profile.portalURL)))
            {
                req.Content = new StringContent(body, Encoding.UTF8, "application/x-www-form-urlencoded");
                var (data, resp) = await SendAsync(req).ConfigureAwait(false);
                using (resp)
                {
                    var html = DecodePortalText(data);
                    if (html.Contains("Dr.COMWebLoginID_3.htm") || html.Contains("Dr.COMWebLoginID_1.htm") || html.Contains("成功登录"))
                        return new LoginOutcome { Success = true, Message = "校园网登录成功" };
                    return new LoginOutcome { Success = false, CredentialError = html.Contains("密码") || html.Contains("Msg=01"), Message = "账号或密码有误，或认证未通过" };
                }
            }
        }

        private async Task<LogoutOutcome> LogoutLegacyDrcomAsync(NetworkProfile profile)
        {
            using (var req = new HttpRequestMessage(HttpMethod.Get, $"{profile.BaseOrigin}/F.htm"))
            {
                var (_, resp) = await SendAsync(req).ConfigureAwait(false);
                resp.Dispose();
                return new LogoutOutcome { Success = true, Message = "已发送断开请求" };
            }
        }

        // MARK: - Protocol 5: Custom HTTP

        private static string ExpandTemplate(string template, string user, string pass, string ip, string mac, bool urlEncode)
        {
            Func<string, string> enc = urlEncode ? (Func<string, string>)EncodeURIComponent : (s => s ?? "");
            return (template ?? "")
                .Replace("{username}", enc(user))
                .Replace("{password}", enc(pass))
                .Replace("{ip}", enc(ip))
                .Replace("{mac}", enc(mac));
        }

        private async Task<PortalStatus> CheckCustomStatusAsync(NetworkProfile profile)
        {
            var ip = GetLocalCampusIPv4();
            if (!string.IsNullOrWhiteSpace(profile.customCheckURL))
            {
                using (var req = new HttpRequestMessage(HttpMethod.Get, NormalizedUrl(profile.customCheckURL)))
                {
                    var (data, resp) = await SendAsync(req).ConfigureAwait(false);
                    using (resp)
                    {
                        var body = DecodePortalText(data);
                        var kw = (profile.customSuccessKeyword ?? "").Trim();
                        bool online = !string.IsNullOrEmpty(kw)
                            ? body.Contains(kw)
                            : ((int)resp.StatusCode == 204 || ((int)resp.StatusCode == 200 && body.Contains("Success")));
                        return new PortalStatus { IsOnline = online, Ip = ip, Uid = profile.username ?? "" };
                    }
                }
            }

            using (var probe = new HttpRequestMessage(HttpMethod.Get, profile.BaseOrigin + "/"))
            {
                var (_, resp) = await SendAsync(probe).ConfigureAwait(false);
                resp.Dispose();
            }
            bool ok = await ProbeDirectInternetAsync().ConfigureAwait(false);
            return new PortalStatus { IsOnline = ok, Ip = ip, Uid = profile.username ?? "" };
        }

        private async Task<LoginOutcome> LoginCustomAsync(NetworkProfile profile, string username, string password, PortalStatus status)
        {
            var ip = (status != null && !string.IsNullOrEmpty(status.Ip)) ? status.Ip : GetLocalCampusIPv4();
            var mac = status?.Mac ?? "000000000000";
            var fullUser = (username ?? "").Trim() + (profile.accountSuffix ?? "");
            var expandedUrl = ExpandTemplate(NormalizedUrl(profile.portalURL), fullUser, password, ip, mac, true);

            HttpMethod method = profile.customMethod == CustomHttpMethodIds.Get ? HttpMethod.Get : HttpMethod.Post;
            using (var req = new HttpRequestMessage(method, expandedUrl))
            {
                if (profile.customMethod == CustomHttpMethodIds.PostForm)
                {
                    var body = ExpandTemplate(profile.customBodyTemplate, fullUser, password, ip, mac, true);
                    req.Content = new StringContent(body, Encoding.UTF8, "application/x-www-form-urlencoded");
                }
                else if (profile.customMethod == CustomHttpMethodIds.PostJson)
                {
                    var body = ExpandTemplate(profile.customBodyTemplate, fullUser, password, ip, mac, false);
                    req.Content = new StringContent(body, Encoding.UTF8, "application/json");
                }

                var (data, resp) = await SendAsync(req).ConfigureAwait(false);
                using (resp)
                {
                    var text = DecodePortalText(data);
                    var kw = (profile.customSuccessKeyword ?? "").Trim();
                    bool ok = !string.IsNullOrEmpty(kw) ? text.Contains(kw) : resp.IsSuccessStatusCode;
                    if (ok) return new LoginOutcome { Success = true, Message = "登录请求已成功" };
                    return new LoginOutcome { Success = false, CredentialError = IsCredentialError(text), Message = $"认证未通过（HTTP {(int)resp.StatusCode}）" };
                }
            }
        }

        private async Task<LogoutOutcome> LogoutCustomAsync(NetworkProfile profile, PortalStatus status)
        {
            if (string.IsNullOrWhiteSpace(profile.customLogoutURL))
                return new LogoutOutcome { Success = false, Message = "当前自定义配置未填写断开网址" };
            var url = ExpandTemplate(NormalizedUrl(profile.customLogoutURL), profile.username ?? "", "", status?.Ip ?? GetLocalCampusIPv4(), status?.Mac ?? "000000000000", true);
            using (var req = new HttpRequestMessage(HttpMethod.Get, url))
            {
                var (_, resp) = await SendAsync(req).ConfigureAwait(false);
                resp.Dispose();
                return new LogoutOutcome { Success = true, Message = "已发送断开请求" };
            }
        }

        private static string DescribeEportalError(int retCode, string msg)
        {
            if (!string.IsNullOrEmpty(msg)) return msg;
            switch (retCode)
            {
                case 1:
                case 4: return "账号或密码有误，请核对后再试";
                case 2: return "设备已经在线";
                case 3: return "认证服务器繁忙，请稍后再试";
                case 5:
                case 6: return "认证响应超时，请稍后再试";
                case 7:
                case 8: return "认证校验失败或超时";
                default: return $"连接失败（错误码 {retCode}）";
            }
        }

        private static bool IsCredentialError(string msg)
        {
            var lower = (msg ?? "").ToLowerInvariant();
            string[] keys = { "密码", "账号", "password", "userid", "ldap", "认证失败", "停机", "欠费", "不存在", "e2553", "e2531" };
            return keys.Any(k => lower.Contains(k));
        }
    }
}
