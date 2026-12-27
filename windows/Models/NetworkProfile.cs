using System;
using System.Collections.Generic;
using System.Text;
using System.Web.Script.Serialization;

namespace AutoNet.Models
{
    public static class PortalProtocolIds
    {
        public const string Auto = "auto";
        public const string DrcomEportal = "drcom_eportal";
        public const string Srun = "srun";
        public const string Ruijie = "ruijie";
        public const string DrcomLegacyPost = "drcom_legacy_post";
        public const string CustomHttp = "custom_http";

        public static readonly (string Id, string DisplayName)[] All =
        {
            (Auto, "自动识别（推荐）"),
            (DrcomEportal, "Dr.COM ePortal"),
            (Srun, "深澜 Srun"),
            (Ruijie, "锐捷 ePortal"),
            (DrcomLegacyPost, "Dr.COM 经典表单"),
            (CustomHttp, "自定义网址请求")
        };
    }

    public static class CustomHttpMethodIds
    {
        public const string Get = "GET";
        public const string PostForm = "POST_FORM";
        public const string PostJson = "POST_JSON";
    }

    public sealed class NetworkProfile
    {
        public string id { get; set; } = Guid.NewGuid().ToString();
        public string name { get; set; } = "新的校园网";
        public bool enabled { get; set; } = true;
        public string protocolType { get; set; } = PortalProtocolIds.Auto;
        public string ssid { get; set; } = "";
        public string portalURL { get; set; } = "";
        public int eportalPort { get; set; } = 801;
        public string accountPrefix { get; set; } = ",0,";
        public string accountSuffix { get; set; } = "";
        public string srunAcId { get; set; } = "1";
        public string ruijieService { get; set; } = "";
        public string customMethod { get; set; } = CustomHttpMethodIds.Get;
        public string customBodyTemplate { get; set; } = "user_account={username}&user_password={password}&wlan_user_ip={ip}";
        public string customCheckURL { get; set; } = "";
        public string customLogoutURL { get; set; } = "";
        public string customSuccessKeyword { get; set; } = "";
        public string username { get; set; } = "";

        public NetworkProfile Clone()
        {
            return (NetworkProfile)MemberwiseClone();
        }

        public (string Scheme, string Host, int? BasePort) ParseEndpoint()
        {
            var raw = (portalURL ?? "").Trim();
            var normalized = raw.Contains("://") ? raw : "http://" + raw;
            if (Uri.TryCreate(normalized, UriKind.Absolute, out var uri) && !string.IsNullOrEmpty(uri.Host))
            {
                int? port = uri.IsDefaultPort ? (int?)null : uri.Port;
                return (uri.Scheme, uri.Host, port);
            }
            return ("http", "172.30.255.42", null);
        }

        public string BaseOrigin
        {
            get
            {
                var ep = ParseEndpoint();
                return ep.BasePort.HasValue ? $"{ep.Scheme}://{ep.Host}:{ep.BasePort.Value}" : $"{ep.Scheme}://{ep.Host}";
            }
        }

        public string DisplayEndpoint
        {
            get
            {
                var ep = ParseEndpoint();
                if (protocolType == PortalProtocolIds.DrcomEportal)
                    return $"{ep.Scheme}://{ep.Host}:{(eportalPort > 0 ? eportalPort : 801)}";
                return (portalURL ?? "").Trim();
            }
        }

        public static NetworkProfile DefaultSzuDorm() => new NetworkProfile
        {
            id = Guid.NewGuid().ToString(),
            name = "深大宿舍区校园网",
            enabled = true,
            protocolType = PortalProtocolIds.DrcomEportal,
            ssid = "",
            portalURL = "http://172.30.255.42",
            eportalPort = 801,
            accountPrefix = ",0,",
            accountSuffix = ""
        };

        public static NetworkProfile DefaultSzuTeaching() => new NetworkProfile
        {
            id = Guid.NewGuid().ToString(),
            name = "深大教学区校园网",
            enabled = true,
            protocolType = PortalProtocolIds.Srun,
            ssid = "SZU_WLAN",
            portalURL = "http://172.30.255.2",
            eportalPort = 801,
            accountPrefix = "",
            accountSuffix = "",
            srunAcId = "1"
        };

        public static NetworkProfile BlankCustom() => new NetworkProfile
        {
            id = Guid.NewGuid().ToString(),
            name = "新的校园网",
            enabled = true,
            protocolType = PortalProtocolIds.Auto,
            ssid = "",
            portalURL = "",
            eportalPort = 801,
            accountPrefix = ",0,",
            accountSuffix = ""
        };

        public static List<(string Title, Func<NetworkProfile> Factory)> BuiltInPresets() =>
            new List<(string, Func<NetworkProfile>)>
            {
                ("深圳大学 · 宿舍区校园网", DefaultSzuDorm),
                ("深圳大学 · 教学区校园网", DefaultSzuTeaching),
                ("通用高校 · Dr.COM ePortal", () => new NetworkProfile
                {
                    name = "高校 Dr.COM 网络",
                    protocolType = PortalProtocolIds.DrcomEportal,
                    portalURL = "http://10.0.0.1",
                    eportalPort = 801,
                    accountPrefix = ",0,"
                }),
                ("通用高校 · 深澜 Srun", () => new NetworkProfile
                {
                    name = "高校深澜网络",
                    protocolType = PortalProtocolIds.Srun,
                    portalURL = "http://10.0.0.55",
                    srunAcId = "1",
                    accountPrefix = ""
                }),
                ("通用高校 · 锐捷 ePortal", () => new NetworkProfile
                {
                    name = "高校锐捷网络",
                    protocolType = PortalProtocolIds.Ruijie,
                    portalURL = "http://10.10.10.10",
                    eportalPort = 80,
                    accountPrefix = ""
                })
            };

        /// <summary>
        /// 100% macOS-interoperable privacy-safe share code (NEVER includes username or password).
        /// </summary>
        public string ExportShareCode()
        {
            var payload = new Dictionary<string, object>
            {
                ["v"] = 1,
                ["name"] = name ?? "",
                ["protocolType"] = protocolType ?? PortalProtocolIds.Auto,
                ["ssid"] = ssid ?? "",
                ["portalURL"] = portalURL ?? "",
                ["eportalPort"] = eportalPort,
                ["accountPrefix"] = accountPrefix ?? "",
                ["accountSuffix"] = accountSuffix ?? "",
                ["srunAcId"] = srunAcId ?? "1",
                ["ruijieService"] = ruijieService ?? "",
                ["customMethod"] = customMethod ?? CustomHttpMethodIds.Get,
                ["customBodyTemplate"] = customBodyTemplate ?? "",
                ["customCheckURL"] = customCheckURL ?? "",
                ["customLogoutURL"] = customLogoutURL ?? "",
                ["customSuccessKeyword"] = customSuccessKeyword ?? ""
            };
            var json = new JavaScriptSerializer().Serialize(payload);
            var b64 = Convert.ToBase64String(Encoding.UTF8.GetBytes(json))
                .Replace('+', '-')
                .Replace('/', '_')
                .TrimEnd('=');
            return "autonet://share/v1/" + b64;
        }

        public static NetworkProfile ImportFromShareCode(string rawInput)
        {
            if (string.IsNullOrWhiteSpace(rawInput)) return null;
            var trimmed = rawInput.Trim();
            string json;
            try
            {
                if (trimmed.StartsWith("autonet://share/v1/", StringComparison.Ordinal))
                {
                    var b64 = trimmed.Substring("autonet://share/v1/".Length)
                        .Replace('-', '+')
                        .Replace('_', '/');
                    int rem = b64.Length % 4;
                    if (rem > 0) b64 += new string('=', 4 - rem);
                    json = Encoding.UTF8.GetString(Convert.FromBase64String(b64));
                }
                else
                {
                    json = trimmed;
                }

                var dict = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(json);
                if (dict == null || !dict.ContainsKey("portalURL")) return null;

                string GetStr(string key, string def = "") =>
                    dict.TryGetValue(key, out var val) && val != null ? Convert.ToString(val) : def;
                int GetInt(string key, int def = 801) =>
                    dict.TryGetValue(key, out var val) && val != null && int.TryParse(Convert.ToString(val), out var n) ? n : def;

                return new NetworkProfile
                {
                    id = Guid.NewGuid().ToString(),
                    name = GetStr("name", "导入的网络"),
                    enabled = true,
                    protocolType = GetStr("protocolType", PortalProtocolIds.Auto),
                    ssid = GetStr("ssid"),
                    portalURL = GetStr("portalURL"),
                    eportalPort = GetInt("eportalPort", 801),
                    accountPrefix = GetStr("accountPrefix", ",0,"),
                    accountSuffix = GetStr("accountSuffix"),
                    srunAcId = GetStr("srunAcId", "1"),
                    ruijieService = GetStr("ruijieService"),
                    customMethod = GetStr("customMethod", CustomHttpMethodIds.Get),
                    customBodyTemplate = GetStr("customBodyTemplate"),
                    customCheckURL = GetStr("customCheckURL"),
                    customLogoutURL = GetStr("customLogoutURL"),
                    customSuccessKeyword = GetStr("customSuccessKeyword"),
                    username = ""
                };
            }
            catch
            {
                return null;
            }
        }
    }
}
