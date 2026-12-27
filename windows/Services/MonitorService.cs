using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.NetworkInformation;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using Microsoft.Win32;
using AutoNet.Models;

namespace AutoNet.Services
{
    public sealed class LogEntry
    {
        public DateTime Timestamp { get; set; }
        public string Level { get; set; } = "INFO";
        public string Message { get; set; } = "";
        public string TimeString => Timestamp.ToString("HH:mm:ss");
    }

    public sealed class AppConfigData
    {
        public List<NetworkProfile> profiles { get; set; } = new List<NetworkProfile>();
        public string selectedProfileId { get; set; } = "";
        public bool autoReconnectEnabled { get; set; } = true;
        public int checkIntervalSeconds { get; set; } = 60;
        public bool checkOnNetworkChange { get; set; } = true;
        public bool checkOnWake { get; set; } = true;
        public bool dailyScheduleEnabled { get; set; } = false;
        public int dailyScheduleHour { get; set; } = 5;
        public int dailyScheduleMinute { get; set; } = 0;
        public bool dailyScheduleForceRelogin { get; set; } = false;
    }

    public sealed class MonitorService
    {
        public static readonly MonitorService Shared = new MonitorService();

        public List<NetworkProfile> Profiles { get; private set; } = new List<NetworkProfile>();
        public string SelectedProfileId { get; private set; } = "";

        public NetworkProfile ActiveProfile =>
            Profiles.FirstOrDefault(p => p.id == SelectedProfileId) ?? Profiles.First();

        public ConnectionStateKind State { get; private set; } = ConnectionStateKind.Unknown;
        public string ErrorMessage { get; private set; } = "";
        public PortalStatus PortalStatus { get; private set; }
        public bool? InternetReachable { get; private set; }
        public string CurrentSsid { get; private set; }
        public DateTime? LastCheckTime { get; private set; }
        public bool IsBusy { get; private set; }
        public bool PausedForCredentialError { get; private set; }
        public bool PausedAfterManualLogout { get; private set; }
        public int? NextCheckCountdown { get; private set; }
        public List<LogEntry> Logs { get; } = new List<LogEntry>();

        // Settings
        public bool AutoReconnectEnabled { get; private set; } = true;
        public int CheckIntervalSeconds { get; private set; } = 60;
        public bool CheckOnNetworkChange { get; private set; } = true;
        public bool CheckOnWake { get; private set; } = true;
        public bool DailyScheduleEnabled { get; private set; } = false;
        public int DailyScheduleHour { get; private set; } = 5;
        public int DailyScheduleMinute { get; private set; } = 0;
        public bool DailyScheduleForceRelogin { get; private set; } = false;
        public bool LaunchAtLogin => AutoStartManager.Shared.IsEnabled;

        public event Action StateChanged;

        private readonly string _configPath;
        private readonly string _logPath;
        private readonly SemaphoreSlim _busyLock = new SemaphoreSlim(1, 1);
        private Timer _pollTimer;
        private Timer _dailyTimer;
        private Timer _countdownTimer;
        private Timer _networkDebounceTimer;
        private DateTime? _nextPollUtc;
        private bool _isWindowVisible;
        private string _lastDailyKey = "";

        private MonitorService()
        {
            var dir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "AutoNet"
            );
            Directory.CreateDirectory(dir);
            _configPath = Path.Combine(dir, "config.json");
            _logPath = Path.Combine(dir, "AutoNet.log");

            LoadConfig();
        }

        private void LoadConfig()
        {
            AppConfigData cfg = null;
            if (File.Exists(_configPath))
            {
                try
                {
                    var text = File.ReadAllText(_configPath, Encoding.UTF8);
                    cfg = new JavaScriptSerializer().Deserialize<AppConfigData>(text);
                }
                catch { }
            }

            if (cfg == null || cfg.profiles == null || cfg.profiles.Count == 0)
            {
                var dorm = NetworkProfile.DefaultSzuDorm();
                var teaching = NetworkProfile.DefaultSzuTeaching();
                Profiles = new List<NetworkProfile> { dorm, teaching };
                SelectedProfileId = dorm.id;
            }
            else
            {
                Profiles = cfg.profiles;
                SelectedProfileId = Profiles.Any(p => p.id == cfg.selectedProfileId) ? cfg.selectedProfileId : Profiles[0].id;
                AutoReconnectEnabled = cfg.autoReconnectEnabled;
                CheckIntervalSeconds = cfg.checkIntervalSeconds;
                CheckOnNetworkChange = cfg.checkOnNetworkChange;
                CheckOnWake = cfg.checkOnWake;
                DailyScheduleEnabled = cfg.dailyScheduleEnabled;
                DailyScheduleHour = cfg.dailyScheduleHour;
                DailyScheduleMinute = cfg.dailyScheduleMinute;
                DailyScheduleForceRelogin = cfg.dailyScheduleForceRelogin;
            }

            SaveConfig();
        }

        private void SaveConfig()
        {
            try
            {
                var cfg = new AppConfigData
                {
                    profiles = Profiles,
                    selectedProfileId = SelectedProfileId,
                    autoReconnectEnabled = AutoReconnectEnabled,
                    checkIntervalSeconds = CheckIntervalSeconds,
                    checkOnNetworkChange = CheckOnNetworkChange,
                    checkOnWake = CheckOnWake,
                    dailyScheduleEnabled = DailyScheduleEnabled,
                    dailyScheduleHour = DailyScheduleHour,
                    dailyScheduleMinute = DailyScheduleMinute,
                    dailyScheduleForceRelogin = DailyScheduleForceRelogin
                };
                var json = new JavaScriptSerializer().Serialize(cfg);
                var tmp = _configPath + ".tmp";
                File.WriteAllText(tmp, json, Encoding.UTF8);
                if (File.Exists(_configPath)) File.Delete(_configPath);
                File.Move(tmp, _configPath);
            }
            catch { }
        }

        public void Start()
        {
            CurrentSsid = PortalClient.GetCurrentWiFiSsid();
            Log("INFO", $"AutoNet 已启动（已加载 {Profiles.Count} 个网络配置）");
            NetworkChange.NetworkAddressChanged += OnNetworkAddressChanged;
            SystemEvents.PowerModeChanged += OnPowerModeChanged;
            RestartPollTimer();
            _dailyTimer = new Timer(_ => EvaluateDailySchedule(), null, TimeSpan.FromSeconds(15), TimeSpan.FromSeconds(30));

            _ = CheckAndAutoLoginAsync("启动自检", allowAutoLogin: true);
        }

        public void Stop()
        {
            NetworkChange.NetworkAddressChanged -= OnNetworkAddressChanged;
            SystemEvents.PowerModeChanged -= OnPowerModeChanged;
            _pollTimer?.Dispose();
            _dailyTimer?.Dispose();
            _countdownTimer?.Dispose();
            _networkDebounceTimer?.Dispose();
        }

        public void SetWindowVisible(bool visible)
        {
            _isWindowVisible = visible;
            if (visible)
            {
                CurrentSsid = PortalClient.GetCurrentWiFiSsid();
                StartCountdownTimerIfNeeded();
            }
            else
            {
                _countdownTimer?.Dispose();
                _countdownTimer = null;
            }
        }

        // MARK: - Settings Mutators

        public void SetAutoReconnect(bool enabled)
        {
            AutoReconnectEnabled = enabled;
            if (enabled)
            {
                PausedAfterManualLogout = false;
                PausedForCredentialError = false;
            }
            SaveConfig();
            RestartPollTimer();
            NotifyChanged();
        }

        public void SetCheckIntervalSeconds(int seconds)
        {
            CheckIntervalSeconds = seconds <= 0 ? 0 : Math.Max(5, Math.Min(86400, seconds));
            SaveConfig();
            RestartPollTimer();
            NotifyChanged();
        }

        public void SetCheckOnNetworkChange(bool enabled)
        {
            CheckOnNetworkChange = enabled;
            SaveConfig();
            NotifyChanged();
        }

        public void SetCheckOnWake(bool enabled)
        {
            CheckOnWake = enabled;
            SaveConfig();
            NotifyChanged();
        }

        public void SetDailySchedule(bool enabled, int hour, int minute, bool forceRelogin)
        {
            DailyScheduleEnabled = enabled;
            DailyScheduleHour = Math.Max(0, Math.Min(23, hour));
            DailyScheduleMinute = Math.Max(0, Math.Min(59, minute));
            DailyScheduleForceRelogin = forceRelogin;
            SaveConfig();
            NotifyChanged();
        }

        public string SetLaunchAtLogin(bool enabled)
        {
            try
            {
                AutoStartManager.Shared.SetEnabled(enabled);
                Log("INFO", enabled ? "已开启开机自动启动" : "已关闭开机自动启动");
                NotifyChanged();
                return null;
            }
            catch (Exception ex)
            {
                Log("ERR", "设置开机自启失败：" + ex.Message);
                return ex.Message;
            }
        }

        // MARK: - Profile Operations

        public bool HasCredentials(NetworkProfile profile) =>
            profile != null && !string.IsNullOrWhiteSpace(profile.username) && CredentialStore.Shared.HasPassword(profile.id);

        public void SelectProfile(string id)
        {
            if (!Profiles.Any(p => p.id == id)) return;
            SelectedProfileId = id;
            PausedForCredentialError = false;
            SaveConfig();
            NotifyChanged();
        }

        public string UpsertProfile(NetworkProfile profile, string newPassword)
        {
            profile.name = (profile.name ?? "").Trim();
            if (string.IsNullOrEmpty(profile.name)) return "请给这个网络起个名字";
            profile.portalURL = (profile.portalURL ?? "").Trim();
            if (string.IsNullOrEmpty(profile.portalURL) || profile.portalURL == "http://" || profile.portalURL == "https://")
                return "请填写校园网登录网址（或点自动识别）";
            profile.username = (profile.username ?? "").Trim();
            profile.ssid = (profile.ssid ?? "").Trim();

            if (!string.IsNullOrEmpty(newPassword))
            {
                try { CredentialStore.Shared.SavePassword(profile.id, newPassword); }
                catch (Exception ex) { return "保存密码失败：" + ex.Message; }
            }

            int idx = Profiles.FindIndex(p => p.id == profile.id);
            if (idx >= 0) Profiles[idx] = profile;
            else Profiles.Add(profile);

            SelectedProfileId = profile.id;
            PausedForCredentialError = false;
            SaveConfig();
            Log("OK", $"已保存网络「{profile.name}」");
            NotifyChanged();
            return null;
        }

        public void ToggleProfileEnabled(string id, bool enabled)
        {
            var p = Profiles.FirstOrDefault(x => x.id == id);
            if (p == null) return;
            p.enabled = enabled;
            SaveConfig();
            NotifyChanged();
        }

        public void DeleteProfile(string id)
        {
            if (Profiles.Count <= 1) return;
            var target = Profiles.FirstOrDefault(p => p.id == id);
            if (target != null) Log("WARN", $"已删除网络「{target.name}」");
            CredentialStore.Shared.DeletePassword(id);
            Profiles.RemoveAll(p => p.id == id);
            if (SelectedProfileId == id) SelectedProfileId = Profiles[0].id;
            SaveConfig();
            NotifyChanged();
        }

        public void ClearPassword(string id)
        {
            CredentialStore.Shared.DeletePassword(id);
            Log("WARN", "已清除该网络保存的密码");
            NotifyChanged();
        }

        public void ResumeAutoReconnect()
        {
            PausedAfterManualLogout = false;
            PausedForCredentialError = false;
            SetAutoReconnect(true);
            _ = CheckAndAutoLoginAsync("恢复自动连接", allowAutoLogin: true);
        }

        // MARK: - Core Actions

        public Task CheckOnlyAsync(string trigger = "手动检查") =>
            CheckAndAutoLoginAsync(trigger, allowAutoLogin: false);

        public Task ManualLoginAsync()
        {
            PausedAfterManualLogout = false;
            PausedForCredentialError = false;
            return CheckAndAutoLoginAsync("手动连接", allowAutoLogin: true, forceLoginAttempt: true);
        }

        public async Task ManualLogoutAsync(bool unbindMac = true)
        {
            if (!await _busyLock.WaitAsync(0).ConfigureAwait(false)) return;
            try
            {
                IsBusy = true;
                NotifyChanged();

                var profile = ActiveProfile;
                Log("INFO", $"[{profile.name}] 正在断开连接...");
                try
                {
                    PortalStatus current = null;
                    try { current = await PortalClient.Shared.CheckStatusAsync(profile).ConfigureAwait(false); } catch { }
                    string acct = !string.IsNullOrEmpty(current?.Uid) ? current.Uid : profile.username;
                    var outcome = await PortalClient.Shared.LogoutAsync(profile, acct, current, unbindMac).ConfigureAwait(false);
                    if (outcome.Success)
                    {
                        PausedAfterManualLogout = true;
                        Log("OK", $"[{profile.name}] {outcome.Message}（已暂停自动重连）");
                    }
                    else
                    {
                        Log("WARN", $"[{profile.name}] {outcome.Message}");
                    }

                    await Task.Delay(1200).ConfigureAwait(false);
                    var after = await PortalClient.Shared.CheckStatusAsync(profile).ConfigureAwait(false);
                    PortalStatus = after;
                    LastCheckTime = DateTime.Now;
                    State = after.IsOnline ? ConnectionStateKind.Online : ConnectionStateKind.LoginRequired;
                }
                catch (Exception ex)
                {
                    Log("ERR", $"断开失败：{ex.Message}");
                }
            }
            finally
            {
                IsBusy = false;
                _busyLock.Release();
                NotifyChanged();
            }
        }

        public async Task ReconnectAsync()
        {
            PausedAfterManualLogout = false;
            PausedForCredentialError = false;
            await ManualLogoutAsync(true).ConfigureAwait(false);
            PausedAfterManualLogout = false;
            await Task.Delay(1400).ConfigureAwait(false);
            await CheckAndAutoLoginAsync("重新连接", allowAutoLogin: true, forceLoginAttempt: true).ConfigureAwait(false);
        }

        private List<NetworkProfile> ResolveCandidates(bool selectedOnly)
        {
            if (selectedOnly) return new List<NetworkProfile> { ActiveProfile };
            var enabled = Profiles.Where(p => p.enabled).ToList();
            if (enabled.Count == 0) return new List<NetworkProfile> { ActiveProfile };

            var ordered = new List<NetworkProfile>();
            if (!string.IsNullOrEmpty(CurrentSsid))
            {
                ordered.AddRange(enabled.Where(p => !string.IsNullOrEmpty(p.ssid) && p.ssid.Equals(CurrentSsid, StringComparison.OrdinalIgnoreCase)));
            }
            var active = enabled.FirstOrDefault(p => p.id == SelectedProfileId);
            if (active != null && !ordered.Any(p => p.id == active.id) &&
                (string.IsNullOrEmpty(active.ssid) || active.ssid.Equals(CurrentSsid ?? "", StringComparison.OrdinalIgnoreCase)))
            {
                ordered.Add(active);
            }
            foreach (var p in enabled.Where(p => string.IsNullOrEmpty(p.ssid)))
            {
                if (!ordered.Any(x => x.id == p.id)) ordered.Add(p);
            }
            return ordered.Count > 0 ? ordered : new List<NetworkProfile> { ActiveProfile };
        }

        public async Task CheckAndAutoLoginAsync(string trigger, bool allowAutoLogin, bool forceLoginAttempt = false)
        {
            if (!await _busyLock.WaitAsync(0).ConfigureAwait(false)) return;
            try
            {
                IsBusy = true;
                var prevState = State;
                if (prevState == ConnectionStateKind.Unknown) State = ConnectionStateKind.Checking;
                CurrentSsid = PortalClient.GetCurrentWiFiSsid();
                NotifyChanged();

                var candidates = ResolveCandidates(forceLoginAttempt);
                NetworkProfile matched = null;
                PortalStatus status = null;
                Exception lastErr = null;

                foreach (var c in candidates)
                {
                    try
                    {
                        status = await PortalClient.Shared.CheckStatusAsync(c).ConfigureAwait(false);
                        matched = c;
                        break;
                    }
                    catch (Exception ex)
                    {
                        lastErr = ex;
                    }
                }

                if (matched == null || status == null)
                {
                    LastCheckTime = DateTime.Now;
                    if (lastErr is PortalUnreachableException)
                    {
                        State = ConnectionStateKind.Unreachable;
                        InternetReachable = await PortalClient.Shared.ProbeDirectInternetAsync().ConfigureAwait(false);
                        if (prevState != ConnectionStateKind.Unreachable || trigger != "定时巡检")
                            Log("INFO", $"[{trigger}] 当前不在校园网环境");
                    }
                    else if (lastErr != null)
                    {
                        State = ConnectionStateKind.Error;
                        ErrorMessage = lastErr.Message;
                        Log("ERR", $"[{trigger}] 检查失败：{lastErr.Message}");
                    }
                    return;
                }

                if (SelectedProfileId != matched.id)
                {
                    SelectedProfileId = matched.id;
                    SaveConfig();
                    Log("INFO", $"已自动切换到「{matched.name}」");
                }

                PortalStatus = status;
                LastCheckTime = DateTime.Now;

                if (status.IsOnline)
                {
                    State = ConnectionStateKind.Online;
                    PausedForCredentialError = false;
                    InternetReachable = await PortalClient.Shared.ProbeDirectInternetAsync().ConfigureAwait(false);
                    if (prevState != ConnectionStateKind.Online || trigger != "定时巡检")
                        Log("OK", $"[{trigger}] [{matched.name}] 已连上网络（IP {status.Ip}）");
                    return;
                }

                State = ConnectionStateKind.LoginRequired;
                InternetReachable = false;

                bool shouldLogin = forceLoginAttempt ||
                    (allowAutoLogin && AutoReconnectEnabled && !PausedAfterManualLogout && !PausedForCredentialError);

                if (!shouldLogin) return;

                string user = (matched.username ?? "").Trim();
                string pwd = CredentialStore.Shared.LoadPassword(matched.id) ?? "";
                if (matched.protocolType != PortalProtocolIds.CustomHttp && (string.IsNullOrEmpty(user) || string.IsNullOrEmpty(pwd)))
                {
                    Log("WARN", $"[{trigger}] [{matched.name}] 尚未填账号密码");
                    return;
                }

                State = ConnectionStateKind.LoggingIn;
                NotifyChanged();
                Log("INFO", $"[{trigger}] 正在连接「{matched.name}」...");

                var outcome = await PortalClient.Shared.LoginAsync(matched, user, pwd, status).ConfigureAwait(false);
                if (outcome.Success)
                {
                    PausedAfterManualLogout = false;
                    PausedForCredentialError = false;
                    await Task.Delay(600).ConfigureAwait(false);
                    try { PortalStatus = await PortalClient.Shared.CheckStatusAsync(matched).ConfigureAwait(false); } catch { }
                    State = ConnectionStateKind.Online;
                    InternetReachable = await PortalClient.Shared.ProbeDirectInternetAsync().ConfigureAwait(false);
                    LastCheckTime = DateTime.Now;
                    Log("OK", $"[{trigger}] [{matched.name}] {outcome.Message}");
                }
                else
                {
                    State = ConnectionStateKind.Error;
                    ErrorMessage = outcome.Message;
                    if (outcome.CredentialError)
                    {
                        PausedForCredentialError = true;
                        Log("ERR", $"[{trigger}] 账号或密码有误（已暂停自动重试）：{outcome.Message}");
                    }
                    else
                    {
                        Log("ERR", $"[{trigger}] 连接失败：{outcome.Message}");
                    }
                }
            }
            catch (Exception ex)
            {
                State = ConnectionStateKind.Error;
                ErrorMessage = ex.Message;
                Log("ERR", $"[{trigger}] {ex.Message}");
            }
            finally
            {
                IsBusy = false;
                ResetNextPollDate();
                _busyLock.Release();
                NotifyChanged();
            }
        }

        // MARK: - Timers & OS Events

        private void RestartPollTimer()
        {
            _pollTimer?.Dispose();
            _pollTimer = null;
            _countdownTimer?.Dispose();
            _countdownTimer = null;
            _nextPollUtc = null;
            NextCheckCountdown = null;

            if (CheckIntervalSeconds <= 0) return;

            ResetNextPollDate();
            var span = TimeSpan.FromSeconds(CheckIntervalSeconds);
            _pollTimer = new Timer(_ => _ = CheckAndAutoLoginAsync("定时巡检", allowAutoLogin: true), null, span, span);
            if (_isWindowVisible) StartCountdownTimerIfNeeded();
        }

        private void StartCountdownTimerIfNeeded()
        {
            _countdownTimer?.Dispose();
            _countdownTimer = null;
            if (!_isWindowVisible || CheckIntervalSeconds <= 0) return;

            _countdownTimer = new Timer(_ =>
            {
                if (_nextPollUtc.HasValue)
                {
                    int rem = Math.Max(0, (int)Math.Ceiling((_nextPollUtc.Value - DateTime.UtcNow).TotalSeconds));
                    if (NextCheckCountdown != rem)
                    {
                        NextCheckCountdown = rem;
                        NotifyChanged();
                    }
                }
            }, null, TimeSpan.FromSeconds(1), TimeSpan.FromSeconds(1));
        }

        private void ResetNextPollDate()
        {
            if (CheckIntervalSeconds > 0)
            {
                _nextPollUtc = DateTime.UtcNow.AddSeconds(CheckIntervalSeconds);
                if (_isWindowVisible) NextCheckCountdown = CheckIntervalSeconds;
            }
            else
            {
                _nextPollUtc = null;
                NextCheckCountdown = null;
            }
        }

        private void EvaluateDailySchedule()
        {
            if (!DailyScheduleEnabled) return;
            var now = DateTime.Now;
            if (now.Hour != DailyScheduleHour || now.Minute != DailyScheduleMinute) return;
            var key = $"{now:yyyy-MM-dd-HH-mm}";
            if (key == _lastDailyKey) return;
            _lastDailyKey = key;

            string label = $"{DailyScheduleHour:D2}:{DailyScheduleMinute:D2}";
            if (DailyScheduleForceRelogin)
            {
                Log("INFO", $"触发每日定时任务（{label}）：重新连接");
                _ = ReconnectAsync();
            }
            else
            {
                Log("INFO", $"触发每日定时任务（{label}）：检查并自动连接");
                _ = CheckAndAutoLoginAsync($"每日定时 {label}", allowAutoLogin: true);
            }
        }

        private void OnNetworkAddressChanged(object sender, EventArgs e)
        {
            if (!CheckOnNetworkChange) return;
            _networkDebounceTimer?.Dispose();
            _networkDebounceTimer = new Timer(_ =>
            {
                _ = CheckAndAutoLoginAsync("网络变化", allowAutoLogin: true);
            }, null, TimeSpan.FromMilliseconds(2500), Timeout.InfiniteTimeSpan);
        }

        private void OnPowerModeChanged(object sender, PowerModeChangedEventArgs e)
        {
            if (e.Mode != PowerModes.Resume || !CheckOnWake) return;
            Log("INFO", "检测到系统唤醒，3 秒后自动检查网络...");
            _ = Task.Delay(3000).ContinueWith(_ => CheckAndAutoLoginAsync("系统唤醒", allowAutoLogin: true));
        }

        // MARK: - Logging

        public void Log(string level, string message)
        {
            var entry = new LogEntry { Timestamp = DateTime.Now, Level = level, Message = message };
            lock (Logs)
            {
                Logs.Insert(0, entry);
                if (Logs.Count > 120) Logs.RemoveRange(120, Logs.Count - 120);
            }
            try
            {
                if (File.Exists(_logPath) && new FileInfo(_logPath).Length > 512_000) File.Delete(_logPath);
                File.AppendAllText(_logPath, $"[{entry.Timestamp:O}] [{level}] {message}\r\n", Encoding.UTF8);
            }
            catch { }
        }

        public void ClearLogs()
        {
            lock (Logs) Logs.Clear();
            NotifyChanged();
        }

        private void NotifyChanged() => StateChanged?.Invoke();
    }
}
