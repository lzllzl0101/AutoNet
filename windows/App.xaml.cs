using System;
using System.Drawing;
using System.Linq;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Forms;
using AutoNet.Models;
using AutoNet.Services;
using Application = System.Windows.Application;

namespace AutoNet
{
    public partial class App : Application
    {
        private Mutex _singleInstanceMutex;
        private NotifyIcon _trayIcon;
        private MainWindow _mainWindow;

        protected override void OnStartup(StartupEventArgs e)
        {
            base.OnStartup(e);

            if (e.Args.Any(a => a.Equals("--self-test", StringComparison.OrdinalIgnoreCase)))
            {
                int code = RunSelfTest();
                Environment.Exit(code);
                return;
            }

            bool createdNew;
            _singleInstanceMutex = new Mutex(true, @"Local\app.autonet.win.singleinstance", out createdNew);
            if (!createdNew)
            {
                Shutdown(0);
                return;
            }

            bool startInBackground = e.Args.Any(a => a.Equals("--background", StringComparison.OrdinalIgnoreCase));

            SetupTrayIcon();
            MonitorService.Shared.StateChanged += OnServiceStateChanged;
            MonitorService.Shared.Start();
            UpdateTrayMenu();

            if (!startInBackground)
            {
                ShowMainWindow();
            }
        }

        private void SetupTrayIcon()
        {
            Icon appIcon = SystemIcons.Application;
            try
            {
                var uri = new Uri("pack://application:,,,/Resources/AutoNet.ico", UriKind.Absolute);
                var streamInfo = GetResourceStream(uri);
                if (streamInfo != null) appIcon = new Icon(streamInfo.Stream);
            }
            catch { }

            _trayIcon = new NotifyIcon
            {
                Icon = appIcon,
                Text = "AutoNet",
                Visible = true
            };
            _trayIcon.DoubleClick += (s, args) => Dispatcher.Invoke(ShowMainWindow);
        }

        private void OnServiceStateChanged()
        {
            Dispatcher.BeginInvoke(new Action(UpdateTrayMenu));
        }

        private void UpdateTrayMenu()
        {
            if (_trayIcon == null) return;
            var svc = MonitorService.Shared;
            string shortState = svc.State switch
            {
                ConnectionStateKind.Online => "已连接",
                ConnectionStateKind.LoginRequired => "未登录",
                ConnectionStateKind.LoggingIn => "连接中...",
                ConnectionStateKind.Checking => "检查中...",
                ConnectionStateKind.Unreachable => "非校园网",
                ConnectionStateKind.Error => "未连上",
                _ => "准备中"
            };

            string tip = $"AutoNet · {svc.ActiveProfile.name}（{shortState}）";
            _trayIcon.Text = tip.Length > 63 ? tip.Substring(0, 63) : tip;

            var menu = new ContextMenuStrip();

            var titleItem = new ToolStripMenuItem($"{svc.ActiveProfile.name} · {shortState}") { Enabled = false };
            menu.Items.Add(titleItem);

            if (svc.PortalStatus != null && !string.IsNullOrEmpty(svc.PortalStatus.Ip))
            {
                string detail = (svc.PortalStatus.IsOnline && svc.PortalStatus.UsedFlowKB > 0)
                    ? $"IP：{svc.PortalStatus.Ip}  ({svc.PortalStatus.FormattedFlow})"
                    : $"IP：{svc.PortalStatus.Ip}";
                menu.Items.Add(new ToolStripMenuItem(detail) { Enabled = false });
            }

            menu.Items.Add(new ToolStripSeparator());

            if (svc.Profiles.Count > 1)
            {
                var switchMenu = new ToolStripMenuItem("切换网络");
                foreach (var p in svc.Profiles)
                {
                    var pid = p.id;
                    var item = new ToolStripMenuItem(p.name) { Checked = p.id == svc.SelectedProfileId };
                    item.Click += (s, a) =>
                    {
                        svc.SelectProfile(pid);
                        _ = svc.CheckAndAutoLoginAsync("切换网络", allowAutoLogin: true);
                    };
                    switchMenu.DropDownItems.Add(item);
                }
                menu.Items.Add(switchMenu);
                menu.Items.Add(new ToolStripSeparator());
            }

            var loginItem = new ToolStripMenuItem("立即连接") { Enabled = !svc.IsBusy };
            loginItem.Click += (s, a) => _ = svc.ManualLoginAsync();
            menu.Items.Add(loginItem);

            var checkItem = new ToolStripMenuItem("检查状态") { Enabled = !svc.IsBusy };
            checkItem.Click += (s, a) => _ = svc.CheckOnlyAsync("托盘检查");
            menu.Items.Add(checkItem);

            var reconnectItem = new ToolStripMenuItem("重新连接") { Enabled = !svc.IsBusy };
            reconnectItem.Click += (s, a) => _ = svc.ReconnectAsync();
            menu.Items.Add(reconnectItem);

            var logoutItem = new ToolStripMenuItem("断开连接") { Enabled = !svc.IsBusy };
            logoutItem.Click += (s, a) => _ = svc.ManualLogoutAsync(true);
            menu.Items.Add(logoutItem);

            menu.Items.Add(new ToolStripSeparator());

            bool autoOn = svc.AutoReconnectEnabled && !svc.PausedAfterManualLogout && !svc.PausedForCredentialError;
            var autoItem = new ToolStripMenuItem(autoOn ? "自动连接：已开启（点击暂停）" : "自动连接：已暂停（点击开启）");
            autoItem.Click += (s, a) =>
            {
                if (autoOn) svc.SetAutoReconnect(false);
                else svc.ResumeAutoReconnect();
            };
            menu.Items.Add(autoItem);

            var openItem = new ToolStripMenuItem("打开 AutoNet...");
            openItem.Click += (s, a) => Dispatcher.Invoke(ShowMainWindow);
            menu.Items.Add(openItem);

            menu.Items.Add(new ToolStripSeparator());

            var quitItem = new ToolStripMenuItem("退出 AutoNet");
            quitItem.Click += (s, a) => Dispatcher.Invoke(ExitApp);
            menu.Items.Add(quitItem);

            _trayIcon.ContextMenuStrip?.Dispose();
            _trayIcon.ContextMenuStrip = menu;
        }

        public void ShowMainWindow()
        {
            if (_mainWindow == null)
            {
                _mainWindow = new MainWindow();
                _mainWindow.Closed += (s, a) =>
                {
                    MonitorService.Shared.SetWindowVisible(false);
                    _mainWindow = null;
                };
            }
            MonitorService.Shared.SetWindowVisible(true);
            _mainWindow.Show();
            if (_mainWindow.WindowState == WindowState.Minimized)
                _mainWindow.WindowState = WindowState.Normal;
            _mainWindow.Activate();
        }

        private void ExitApp()
        {
            MonitorService.Shared.Stop();
            if (_trayIcon != null)
            {
                _trayIcon.Visible = false;
                _trayIcon.Dispose();
                _trayIcon = null;
            }
            _mainWindow?.Close();
            _singleInstanceMutex?.ReleaseMutex();
            _singleInstanceMutex?.Dispose();
            Shutdown(0);
        }

        private static int RunSelfTest()
        {
            try
            {
                // 1. JSONP parsing
                var sample = Encoding.UTF8.GetBytes("   dr1002({\"result\":1,\"v46ip\":\"10.0.0.2\",\"olmac\":\"001122334455\",\"uid\":\"2026000001\",\"flow\":10240,\"time\":60})  ");
                var parsed = PortalClient.ParseJsonp(sample);
                if (Convert.ToInt32(parsed["result"]) != 1) throw new Exception("JSONP result mismatch");
                if (Convert.ToString(parsed["v46ip"]) != "10.0.0.2") throw new Exception("JSONP ip mismatch");

                // 2. Dr.COM encoding & IP integer conversion
                if (PortalClient.EncodeURIComponent(",0,2026000001") != "%2C0%2C2026000001")
                    throw new Exception("EncodeURIComponent comma failed");
                if (PortalClient.EncodeURIComponent("a+b&c=d#e%f") != "a%2Bb%26c%3Dd%23e%25f")
                    throw new Exception("EncodeURIComponent special chars failed");
                if (PortalClient.IpToUInt32String("10.0.0.2") != "167772162")
                    throw new Exception("IpToUInt32String failed");

                // 3. Srun crypto primitives
                var hmd5 = PortalClient.SrunHmacMd5("secret", "123456");
                if (hmd5.Length != 32) throw new Exception("SrunHmacMd5 failed");
                var sha = PortalClient.SrunSha1("autonet-test");
                if (sha.Length != 40) throw new Exception("SrunSha1 failed");
                var xenc = PortalClient.SrunBase64(PortalClient.SrunXEncode("{\"username\":\"u\"}", "tok"));
                if (string.IsNullOrEmpty(xenc)) throw new Exception("SrunXEncode failed");

                // 4. Privacy-safe share code round-trip (macOS <-> Windows interoperable)
                var p = new NetworkProfile
                {
                    name = "Test",
                    protocolType = PortalProtocolIds.DrcomEportal,
                    ssid = "CampusWiFi",
                    portalURL = "https://portal.example.edu.cn:8443",
                    eportalPort = 801,
                    accountPrefix = ",0,",
                    username = "2026000001"
                };
                var code = p.ExportShareCode();
                if (!code.StartsWith("autonet://share/v1/")) throw new Exception("Share code prefix mismatch");
                var decoded = NetworkProfile.ImportFromShareCode(code);
                if (decoded == null || decoded.name != "Test" || decoded.portalURL != p.portalURL || !string.IsNullOrEmpty(decoded.username))
                    throw new Exception("Share code round-trip failed");

                // 5. Windows DPAPI encrypt/decrypt round-trip
                var testId = "selftest-" + Guid.NewGuid().ToString("N");
                CredentialStore.Shared.SavePassword("TestPass#123!", testId);
                var loaded = CredentialStore.Shared.LoadPassword(testId);
                CredentialStore.Shared.DeletePassword(testId);
                if (loaded != "TestPass#123!") throw new Exception("DPAPI round-trip failed");

                Console.WriteLine("self-test passed");
                return 0;
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("self-test failed: " + ex);
                return 1;
            }
        }
    }
}
