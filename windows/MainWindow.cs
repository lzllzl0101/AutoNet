using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using AutoNet.Models;
using AutoNet.Services;

namespace AutoNet
{
    public sealed class MainWindow : Window
    {
        // Warm vermilion + warm paper palette matching AutoNet macOS & 一船人 family
        private static readonly SolidColorBrush BrandBrush = BrushFromHex("#E84F3D");
        private static readonly SolidColorBrush BrandTintBrush = BrushFromHex("#1CE84F3D");
        private static readonly SolidColorBrush OnlineBrush = BrushFromHex("#29AD6B");
        private static readonly SolidColorBrush WarnBrush = BrushFromHex("#EB8F1F");
        private static readonly SolidColorBrush DangerBrush = BrushFromHex("#E04040");
        private static readonly SolidColorBrush CanvasBrush = BrushFromHex("#F7F5F2");
        private static readonly SolidColorBrush CardBrush = BrushFromHex("#FFFFFF");
        private static readonly SolidColorBrush BorderBrushSoft = BrushFromHex("#EAE5DF");
        private static readonly SolidColorBrush TextPrimary = BrushFromHex("#1F1C1A");
        private static readonly SolidColorBrush TextSecondary = BrushFromHex("#736D67");
        private static readonly SolidColorBrush SubtlePill = BrushFromHex("#EFECE7");

        private int _currentTab = 0; // 0=连接, 1=网络, 2=设置
        private readonly Border _toastBar;
        private readonly TextBlock _toastText;
        private CancellationTokenSource _toastCts;
        private readonly ContentControl _pageHost;
        private readonly Button[] _tabButtons = new Button[3];

        private string _quickUserDraft = "";
        private string _quickPassDraft = "";
        private string _lastDraftProfileId = "";

        public MainWindow()
        {
            Title = "AutoNet";
            Width = 456;
            Height = 620;
            ResizeMode = ResizeMode.CanMinimize;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            Background = CanvasBrush;
            FontFamily = new FontFamily("Microsoft YaHei UI, Segoe UI");

            try
            {
                Icon = new BitmapImage(new Uri("pack://application:,,,/Resources/AutoNetIcon.png", UriKind.Absolute));
            }
            catch { }

            var root = new DockPanel { LastChildFill = true };

            // Top Nav Bar
            var topBar = BuildTopBar();
            DockPanel.SetDock(topBar, Dock.Top);
            root.Children.Add(topBar);

            // Toast Banner
            _toastText = new TextBlock
            {
                FontSize = 12,
                FontWeight = FontWeights.Medium,
                Foreground = TextPrimary,
                TextWrapping = TextWrapping.Wrap,
                VerticalAlignment = VerticalAlignment.Center
            };
            _toastBar = new Border
            {
                Visibility = Visibility.Collapsed,
                Padding = new Thickness(16, 8, 16, 8),
                BorderBrush = BorderBrushSoft,
                BorderThickness = new Thickness(0, 0, 0, 1),
                Child = _toastText
            };
            DockPanel.SetDock(_toastBar, Dock.Top);
            root.Children.Add(_toastBar);

            // Page Content Host
            _pageHost = new ContentControl { Margin = new Thickness(0) };
            root.Children.Add(_pageHost);

            Content = root;

            MonitorService.Shared.StateChanged += OnServiceChanged;
            Closed += (s, e) => MonitorService.Shared.StateChanged -= OnServiceChanged;

            SyncQuickDraftIfProfileChanged();
            RenderCurrentTab();
        }

        private static SolidColorBrush BrushFromHex(string hex)
        {
            var b = (SolidColorBrush)new BrushConverter().ConvertFromString(hex);
            b.Freeze();
            return b;
        }

        private void OnServiceChanged()
        {
            Dispatcher.BeginInvoke(new Action(() =>
            {
                SyncQuickDraftIfProfileChanged();
                RenderCurrentTab();
            }));
        }

        private void SyncQuickDraftIfProfileChanged()
        {
            var active = MonitorService.Shared.ActiveProfile;
            if (active.id != _lastDraftProfileId)
            {
                _lastDraftProfileId = active.id;
                _quickUserDraft = active.username ?? "";
                _quickPassDraft = "";
            }
        }

        private void ShowToast(string message, bool isError = false)
        {
            _toastCts?.Cancel();
            _toastCts = new CancellationTokenSource();
            var ct = _toastCts.Token;

            _toastText.Text = message;
            _toastText.Foreground = isError ? DangerBrush : OnlineBrush;
            _toastBar.Background = isError ? BrushFromHex("#1CE04040") : BrushFromHex("#1C29AD6B");
            _toastBar.Visibility = Visibility.Visible;

            _ = Task.Delay(isError ? 5000 : 2800, ct).ContinueWith(t =>
            {
                if (!t.IsCanceled)
                    Dispatcher.BeginInvoke(new Action(() => _toastBar.Visibility = Visibility.Collapsed));
            });
        }

        // MARK: - Top Navigation

        private UIElement BuildTopBar()
        {
            var grid = new Grid { Margin = new Thickness(18, 12, 18, 12) };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var brandPanel = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            try
            {
                var img = new Image
                {
                    Source = new BitmapImage(new Uri("pack://application:,,,/Resources/AutoNetIcon.png", UriKind.Absolute)),
                    Width = 24,
                    Height = 24,
                    Margin = new Thickness(0, 0, 8, 0)
                };
                RenderOptions.SetBitmapScalingMode(img, BitmapScalingMode.HighQuality);
                brandPanel.Children.Add(img);
            }
            catch { }
            brandPanel.Children.Add(new TextBlock
            {
                Text = "AutoNet",
                FontSize = 15,
                FontWeight = FontWeights.Bold,
                Foreground = TextPrimary,
                VerticalAlignment = VerticalAlignment.Center
            });
            grid.Children.Add(brandPanel);

            var pillBox = new Border
            {
                Background = SubtlePill,
                CornerRadius = new CornerRadius(14),
                Padding = new Thickness(3)
            };
            var pillStack = new StackPanel { Orientation = Orientation.Horizontal };
            string[] titles = { "连接", "网络", "设置" };
            for (int i = 0; i < 3; i++)
            {
                int idx = i;
                var btn = new Button
                {
                    Content = titles[i],
                    FontSize = 12,
                    Padding = new Thickness(12, 4, 12, 4),
                    BorderThickness = new Thickness(0),
                    Cursor = Cursors.Hand,
                    Style = CreateRoundedButtonStyle(11)
                };
                btn.Click += (s, e) => { _currentTab = idx; RenderCurrentTab(); };
                _tabButtons[i] = btn;
                pillStack.Children.Add(btn);
            }
            pillBox.Child = pillStack;
            Grid.SetColumn(pillBox, 2);
            grid.Children.Add(pillBox);

            return new Border
            {
                Background = CardBrush,
                BorderBrush = BorderBrushSoft,
                BorderThickness = new Thickness(0, 0, 0, 1),
                Child = grid
            };
        }

        private void UpdateTabButtonStyles()
        {
            for (int i = 0; i < 3; i++)
            {
                bool active = i == _currentTab;
                _tabButtons[i].Background = active ? BrandTintBrush : Brushes.Transparent;
                _tabButtons[i].Foreground = active ? BrandBrush : TextSecondary;
                _tabButtons[i].FontWeight = active ? FontWeights.SemiBold : FontWeights.Normal;
            }
        }

        private void RenderCurrentTab()
        {
            UpdateTabButtonStyles();
            _pageHost.Content = _currentTab switch
            {
                0 => BuildConnectPage(),
                1 => BuildNetworksPage(),
                _ => BuildSettingsPage()
            };
        }

        // MARK: - Tab 0: Connect Home

        private UIElement BuildConnectPage()
        {
            var svc = MonitorService.Shared;
            var active = svc.ActiveProfile;
            bool hasCreds = svc.HasCredentials(active);
            bool needsQuickSetup = (active.protocolType != PortalProtocolIds.CustomHttp && !hasCreds) || svc.PausedForCredentialError;
            var statusBrush = GetStatusBrush(svc.State);

            var stack = new StackPanel { Margin = new Thickness(16) };

            // Hero Card
            var heroInner = new StackPanel();

            // Header row inside hero card
            var topRow = new DockPanel { Margin = new Thickness(0, 0, 0, 14) };
            var refreshBtn = MakeSecondaryButton("↻", 8, 3);
            refreshBtn.ToolTip = "重新检查当前网络状态";
            refreshBtn.IsEnabled = !svc.IsBusy;
            refreshBtn.Click += (s, e) => _ = svc.CheckOnlyAsync("手动检查");
            DockPanel.SetDock(refreshBtn, Dock.Right);
            topRow.Children.Add(refreshBtn);

            if (svc.Profiles.Count > 1)
            {
                var combo = new ComboBox
                {
                    FontSize = 12,
                    Padding = new Thickness(8, 3, 8, 3),
                    MinWidth = 150,
                    HorizontalAlignment = HorizontalAlignment.Left
                };
                foreach (var p in svc.Profiles)
                {
                    combo.Items.Add(new ComboBoxItem { Content = p.name, Tag = p.id });
                }
                combo.SelectedIndex = Math.Max(0, svc.Profiles.FindIndex(p => p.id == active.id));
                combo.SelectionChanged += (s, e) =>
                {
                    if (combo.SelectedItem is ComboBoxItem ci && ci.Tag is string pid && pid != svc.SelectedProfileId)
                    {
                        svc.SelectProfile(pid);
                        _ = svc.CheckOnlyAsync("切换网络");
                    }
                };
                topRow.Children.Add(combo);
            }
            else
            {
                topRow.Children.Add(new TextBlock
                {
                    Text = "●  " + active.name,
                    FontSize = 12,
                    Foreground = TextSecondary,
                    VerticalAlignment = VerticalAlignment.Center
                });
            }
            heroInner.Children.Add(topRow);

            // Status Orb + Headline
            var orb = new Border
            {
                Width = 64,
                Height = 64,
                CornerRadius = new CornerRadius(32),
                Background = new SolidColorBrush(Color.FromArgb(38, statusBrush.Color.R, statusBrush.Color.G, statusBrush.Color.B)),
                HorizontalAlignment = HorizontalAlignment.Center,
                Margin = new Thickness(0, 2, 0, 10),
                Child = new TextBlock
                {
                    Text = svc.IsBusy ? "…" : (svc.State == ConnectionStateKind.Online ? "✓" : (svc.State == ConnectionStateKind.Error ? "!" : "◎")),
                    FontSize = 26,
                    FontWeight = FontWeights.Bold,
                    Foreground = statusBrush,
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center
                }
            };
            heroInner.Children.Add(orb);

            heroInner.Children.Add(new TextBlock
            {
                Text = FriendlyHeadline(svc),
                FontSize = 20,
                FontWeight = FontWeights.Bold,
                Foreground = TextPrimary,
                HorizontalAlignment = HorizontalAlignment.Center,
                Margin = new Thickness(0, 0, 0, 4)
            });

            heroInner.Children.Add(new TextBlock
            {
                Text = FriendlySubtitle(svc),
                FontSize = 12,
                Foreground = TextSecondary,
                TextWrapping = TextWrapping.Wrap,
                TextAlignment = TextAlignment.Center,
                HorizontalAlignment = HorizontalAlignment.Center,
                Margin = new Thickness(0, 0, 0, 16)
            });

            if (needsQuickSetup)
            {
                if (svc.PausedForCredentialError)
                {
                    heroInner.Children.Add(new TextBlock
                    {
                        Text = "刚才提示账号或密码有误，请重新核对：",
                        FontSize = 11.5,
                        Foreground = DangerBrush,
                        Margin = new Thickness(0, 0, 0, 6)
                    });
                }

                var userBox = MakeTextBox("输入校园卡号 / 账号", _quickUserDraft);
                userBox.TextChanged += (s, e) => _quickUserDraft = userBox.Text;
                userBox.Margin = new Thickness(0, 0, 0, 8);
                heroInner.Children.Add(userBox);

                var passBox = new PasswordBox
                {
                    Padding = new Thickness(8, 6, 8, 6),
                    FontSize = 12.5,
                    BorderBrush = BorderBrushSoft,
                    Margin = new Thickness(0, 0, 0, 10)
                };
                if (!string.IsNullOrEmpty(_quickPassDraft)) passBox.Password = _quickPassDraft;
                passBox.PasswordChanged += (s, e) => _quickPassDraft = passBox.Password;
                passBox.KeyDown += (s, e) => { if (e.Key == Key.Enter) QuickSaveAndConnect(); };
                heroInner.Children.Add(passBox);

                var connectBtn = MakePrimaryButton(svc.State == ConnectionStateKind.Online ? "保存密码，下次断网自动连" : "保存并立即连接");
                connectBtn.IsEnabled = !svc.IsBusy;
                connectBtn.Click += (s, e) => QuickSaveAndConnect();
                heroInner.Children.Add(connectBtn);

                var hintRow = new DockPanel { Margin = new Thickness(0, 8, 0, 0) };
                var editLink = new Button
                {
                    Content = "改网址 / 换学校",
                    Background = Brushes.Transparent,
                    BorderThickness = new Thickness(0),
                    Foreground = BrandBrush,
                    FontSize = 11.5,
                    Cursor = Cursors.Hand
                };
                editLink.Click += (s, e) => OpenProfileEditor(active.Clone(), false);
                DockPanel.SetDock(editLink, Dock.Right);
                hintRow.Children.Add(editLink);
                hintRow.Children.Add(new TextBlock
                {
                    Text = "密码加密存在本机 Windows 安全凭据中",
                    FontSize = 10.5,
                    Foreground = TextSecondary,
                    VerticalAlignment = VerticalAlignment.Center
                });
                heroInner.Children.Add(hintRow);
            }
            else if (svc.State == ConnectionStateKind.Online)
            {
                var btnGrid = new Grid();
                btnGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                btnGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(10) });
                btnGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

                var reloginBtn = MakeSecondaryButton("重新连接", 12, 8);
                reloginBtn.IsEnabled = !svc.IsBusy;
                reloginBtn.Click += (s, e) => _ = svc.ReconnectAsync();
                Grid.SetColumn(reloginBtn, 0);
                btnGrid.Children.Add(reloginBtn);

                var logoutBtn = MakeSecondaryButton("断开连接", 12, 8, DangerBrush);
                logoutBtn.IsEnabled = !svc.IsBusy;
                logoutBtn.Click += (s, e) => _ = svc.ManualLogoutAsync(true);
                Grid.SetColumn(logoutBtn, 2);
                btnGrid.Children.Add(logoutBtn);

                heroInner.Children.Add(btnGrid);
            }
            else
            {
                var loginBtn = MakePrimaryButton(svc.IsBusy ? "正在连接..." : "一键连接网络");
                loginBtn.IsEnabled = !svc.IsBusy;
                loginBtn.Click += (s, e) => _ = svc.ManualLoginAsync();
                heroInner.Children.Add(loginBtn);

                if (svc.PausedAfterManualLogout)
                {
                    heroInner.Children.Add(new TextBlock
                    {
                        Text = "你刚才手动断开了网络，重新连接后会自动恢复断线重连。",
                        FontSize = 11,
                        Foreground = TextSecondary,
                        TextAlignment = TextAlignment.Center,
                        Margin = new Thickness(0, 8, 0, 0)
                    });
                }
            }

            stack.Children.Add(WrapCard(heroInner, 18, new Thickness(0, 0, 0, 12)));

            // Auto-reconnect card
            var autoInner = new StackPanel();
            var autoRow = new DockPanel();
            var autoToggle = new CheckBox
            {
                IsChecked = svc.AutoReconnectEnabled,
                VerticalAlignment = VerticalAlignment.Center
            };
            autoToggle.Click += (s, e) => svc.SetAutoReconnect(autoToggle.IsChecked == true);
            DockPanel.SetDock(autoToggle, Dock.Right);
            autoRow.Children.Add(autoToggle);

            var autoText = new StackPanel();
            autoText.Children.Add(new TextBlock { Text = "自动保持在线", FontSize = 14, FontWeight = FontWeights.SemiBold, Foreground = TextPrimary });
            autoText.Children.Add(new TextBlock { Text = "断网、切回校园网或系统唤醒时自动帮你连上", FontSize = 11.5, Foreground = TextSecondary, Margin = new Thickness(0, 2, 0, 0) });
            autoRow.Children.Add(autoText);
            autoInner.Children.Add(autoRow);

            if (svc.AutoReconnectEnabled)
            {
                autoInner.Children.Add(new Border { Height = 1, Background = BorderBrushSoft, Margin = new Thickness(0, 12, 0, 10) });
                var freqRow = new DockPanel();
                var chips = new StackPanel { Orientation = Orientation.Horizontal };
                foreach (var (sec, lbl) in new[] { (60, "1分钟"), (180, "3分钟"), (300, "5分钟") })
                {
                    bool isCur = svc.CheckIntervalSeconds == sec;
                    var chip = new Button
                    {
                        Content = lbl,
                        FontSize = 11.5,
                        Padding = new Thickness(9, 3, 9, 3),
                        Margin = new Thickness(4, 0, 0, 0),
                        Background = isCur ? BrandTintBrush : SubtlePill,
                        Foreground = isCur ? BrandBrush : TextPrimary,
                        FontWeight = isCur ? FontWeights.SemiBold : FontWeights.Normal,
                        BorderThickness = new Thickness(0),
                        Cursor = Cursors.Hand,
                        Style = CreateRoundedButtonStyle(10)
                    };
                    chip.Click += (s, e) => { svc.SetCheckIntervalSeconds(sec); ShowToast($"已设为每 {lbl} 自动检查一次"); };
                    chips.Children.Add(chip);
                }
                var moreBtn = new Button
                {
                    Content = "更多 ›",
                    FontSize = 11.5,
                    Background = Brushes.Transparent,
                    Foreground = BrandBrush,
                    BorderThickness = new Thickness(0),
                    Margin = new Thickness(6, 0, 0, 0),
                    Cursor = Cursors.Hand
                };
                moreBtn.Click += (s, e) => { _currentTab = 2; RenderCurrentTab(); };
                chips.Children.Add(moreBtn);
                DockPanel.SetDock(chips, Dock.Right);
                freqRow.Children.Add(chips);
                freqRow.Children.Add(new TextBlock { Text = "检查频率", FontSize = 11.5, Foreground = TextSecondary, VerticalAlignment = VerticalAlignment.Center });
                autoInner.Children.Add(freqRow);
            }
            stack.Children.Add(WrapCard(autoInner, 15, new Thickness(0, 0, 0, 10)));

            // Bottom subtle live strip (only when online)
            if (svc.PortalStatus != null && svc.PortalStatus.IsOnline)
            {
                var st = svc.PortalStatus;
                var strip = new DockPanel { Margin = new Thickness(4, 2, 4, 0) };
                if (!string.IsNullOrEmpty(st.Ip))
                {
                    var ipBtn = new Button
                    {
                        Content = st.Ip + "  ❐",
                        FontSize = 11,
                        FontFamily = new FontFamily("Consolas, Segoe UI"),
                        Foreground = TextSecondary,
                        Background = Brushes.Transparent,
                        BorderThickness = new Thickness(0),
                        Cursor = Cursors.Hand,
                        ToolTip = "点击复制本机 IP"
                    };
                    ipBtn.Click += (s, e) =>
                    {
                        Clipboard.SetText(st.Ip);
                        ShowToast($"已复制本机 IP：{st.Ip}");
                    };
                    DockPanel.SetDock(ipBtn, Dock.Right);
                    strip.Children.Add(ipBtn);
                }

                var parts = new List<string>();
                if (!string.IsNullOrEmpty(st.Uid))
                    parts.Add(string.IsNullOrEmpty(st.Name) ? st.Uid : $"{st.Name} · {st.Uid}");
                if (st.UsedFlowKB > 0)
                    parts.Add($"已用 {st.FormattedFlow}");
                strip.Children.Add(new TextBlock
                {
                    Text = string.Join("   ", parts),
                    FontSize = 11,
                    Foreground = TextSecondary,
                    VerticalAlignment = VerticalAlignment.Center
                });
                stack.Children.Add(strip);
            }

            return new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = stack };
        }

        private void QuickSaveAndConnect()
        {
            var svc = MonitorService.Shared;
            var user = (_quickUserDraft ?? "").Trim();
            if (string.IsNullOrEmpty(user)) { ShowToast("请先输入你的账号", true); return; }
            bool hasExisting = CredentialStore.Shared.HasPassword(svc.ActiveProfile.id);
            if (string.IsNullOrEmpty(_quickPassDraft) && !hasExisting) { ShowToast("请先输入你的密码", true); return; }

            var updated = svc.ActiveProfile.Clone();
            updated.username = user;
            var err = svc.UpsertProfile(updated, string.IsNullOrEmpty(_quickPassDraft) ? null : _quickPassDraft);
            if (err != null) { ShowToast(err, true); return; }

            _quickPassDraft = "";
            if (svc.State == ConnectionStateKind.Online)
                ShowToast("已保存账号密码，下次断网或唤醒会自动帮你连上");
            else
                _ = svc.ManualLoginAsync();
        }

        // MARK: - Tab 1: Networks

        private UIElement BuildNetworksPage()
        {
            var svc = MonitorService.Shared;
            var root = new DockPanel();

            var header = new DockPanel { Margin = new Thickness(16, 14, 16, 12) };
            var actions = new StackPanel { Orientation = Orientation.Horizontal };

            var presetBtn = MakeSecondaryButton("高校预设 ▾", 10, 5);
            presetBtn.Margin = new Thickness(0, 0, 6, 0);
            presetBtn.Click += (s, e) =>
            {
                var cm = new ContextMenu();
                foreach (var (title, factory) in NetworkProfile.BuiltInPresets())
                {
                    var mi = new MenuItem { Header = title };
                    mi.Click += (ms, me) => OpenProfileEditor(factory(), true);
                    cm.Items.Add(mi);
                }
                cm.Items.Add(new Separator());
                var imp = new MenuItem { Header = "粘贴好友分享码导入..." };
                imp.Click += (ms, me) => OpenImportDialog();
                cm.Items.Add(imp);
                cm.PlacementTarget = presetBtn;
                cm.IsOpen = true;
            };
            actions.Children.Add(presetBtn);

            var addBtn = MakePrimaryButton("+ 添加", 10, 5);
            addBtn.FontSize = 12;
            addBtn.Click += (s, e) => OpenProfileEditor(NetworkProfile.BlankCustom(), true);
            actions.Children.Add(addBtn);

            DockPanel.SetDock(actions, Dock.Right);
            header.Children.Add(actions);

            var titleStack = new StackPanel();
            titleStack.Children.Add(new TextBlock { Text = "我的网络", FontSize = 15, FontWeight = FontWeights.Bold, Foreground = TextPrimary });
            titleStack.Children.Add(new TextBlock { Text = "不同地方的校园网各存一个，切网自动匹配", FontSize = 11, Foreground = TextSecondary });
            header.Children.Add(titleStack);

            DockPanel.SetDock(header, Dock.Top);
            root.Children.Add(header);

            var list = new StackPanel { Margin = new Thickness(16, 0, 16, 16) };
            foreach (var p in svc.Profiles)
            {
                var prof = p;
                bool isSel = prof.id == svc.SelectedProfileId;
                bool hasPwd = svc.HasCredentials(prof);

                var cardInner = new StackPanel();
                var r1 = new DockPanel { Margin = new Thickness(0, 0, 0, 8) };
                var enChk = new CheckBox { IsChecked = prof.enabled, VerticalAlignment = VerticalAlignment.Center };
                enChk.Click += (s, e) => svc.ToggleProfileEnabled(prof.id, enChk.IsChecked == true);
                DockPanel.SetDock(enChk, Dock.Right);
                r1.Children.Add(enChk);

                var meta = new StackPanel();
                meta.Children.Add(new TextBlock
                {
                    Text = (isSel ? "● " : "") + prof.name,
                    FontSize = 13.5,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = isSel ? BrandBrush : TextPrimary
                });
                meta.Children.Add(new TextBlock
                {
                    Text = string.IsNullOrEmpty(prof.portalURL) ? "未填写网址" : prof.portalURL,
                    FontSize = 11,
                    Foreground = TextSecondary
                });
                r1.Children.Add(meta);
                cardInner.Children.Add(r1);

                var r2 = new DockPanel();
                var btns = new StackPanel { Orientation = Orientation.Horizontal };
                if (!isSel)
                {
                    var useBtn = MakeSecondaryButton("使用", 8, 3);
                    useBtn.Margin = new Thickness(0, 0, 5, 0);
                    useBtn.Click += (s, e) => { svc.SelectProfile(prof.id); _currentTab = 0; RenderCurrentTab(); _ = svc.CheckOnlyAsync("切换网络"); };
                    btns.Children.Add(useBtn);
                }

                var shareBtn = MakeSecondaryButton("分享", 8, 3);
                shareBtn.Margin = new Thickness(0, 0, 5, 0);
                shareBtn.ToolTip = "复制脱敏分享码（不含账号密码）";
                shareBtn.Click += (s, e) =>
                {
                    Clipboard.SetText(prof.ExportShareCode());
                    ShowToast("已复制分享码（不含你的账号密码），发给同学导入即可");
                };
                btns.Children.Add(shareBtn);

                var editBtn = MakeSecondaryButton("编辑", 8, 3);
                editBtn.Margin = new Thickness(0, 0, 5, 0);
                editBtn.Click += (s, e) => OpenProfileEditor(prof.Clone(), false);
                btns.Children.Add(editBtn);

                if (svc.Profiles.Count > 1)
                {
                    var delBtn = MakeSecondaryButton("删", 7, 3, DangerBrush);
                    delBtn.Click += (s, e) => { svc.DeleteProfile(prof.id); ShowToast($"已删除「{prof.name}」"); };
                    btns.Children.Add(delBtn);
                }

                DockPanel.SetDock(btns, Dock.Right);
                r2.Children.Add(btns);
                r2.Children.Add(new TextBlock
                {
                    Text = hasPwd ? $"🔒 已存账号 {prof.username}" : "未填账号密码",
                    FontSize = 11,
                    Foreground = hasPwd ? OnlineBrush : WarnBrush,
                    VerticalAlignment = VerticalAlignment.Center
                });
                cardInner.Children.Add(r2);

                list.Children.Add(WrapCard(cardInner, 13, new Thickness(0, 0, 0, 10), isSel ? BrandBrush : null));
            }

            root.Children.Add(new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = list });
            return root;
        }

        // MARK: - Tab 2: Settings

        private UIElement BuildSettingsPage()
        {
            var svc = MonitorService.Shared;
            var stack = new StackPanel { Margin = new Thickness(16) };

            // Interval Card
            var intInner = new StackPanel();
            intInner.Children.Add(new TextBlock { Text = "多久自动检查一次网络？", FontSize = 13.5, FontWeight = FontWeights.SemiBold, Foreground = TextPrimary, Margin = new Thickness(0, 0, 0, 10) });

            var wrap = new WrapPanel { Margin = new Thickness(0, 0, 0, 8) };
            foreach (var (lbl, sec) in new[] { ("不定时查", 0), ("30 秒", 30), ("1 分钟", 60), ("3 分钟", 180), ("5 分钟", 300), ("10 分钟", 600), ("30 分钟", 1800) })
            {
                bool active = svc.CheckIntervalSeconds == sec;
                var b = new Button
                {
                    Content = lbl,
                    FontSize = 11.5,
                    Padding = new Thickness(10, 4, 10, 4),
                    Margin = new Thickness(0, 0, 6, 6),
                    Background = active ? BrandTintBrush : SubtlePill,
                    Foreground = active ? BrandBrush : TextPrimary,
                    FontWeight = active ? FontWeights.SemiBold : FontWeights.Normal,
                    BorderThickness = new Thickness(0),
                    Cursor = Cursors.Hand,
                    Style = CreateRoundedButtonStyle(8)
                };
                b.Click += (s, e) => { svc.SetCheckIntervalSeconds(sec); ShowToast($"检查间隔已设为：{FormatInterval(sec)}"); };
                wrap.Children.Add(b);
            }
            intInner.Children.Add(wrap);

            var customRow = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            customRow.Children.Add(new TextBlock { Text = "自定义", FontSize = 11.5, Foreground = TextSecondary, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 6, 0) });
            var numBox = MakeTextBox("数字", svc.CheckIntervalSeconds > 0 ? (svc.CheckIntervalSeconds % 60 == 0 ? (svc.CheckIntervalSeconds / 60).ToString() : svc.CheckIntervalSeconds.ToString()) : "");
            numBox.Width = 60;
            numBox.Margin = new Thickness(0, 0, 6, 0);
            customRow.Children.Add(numBox);
            var unitCombo = new ComboBox { Width = 68, FontSize = 12, Margin = new Thickness(0, 0, 6, 0) };
            unitCombo.Items.Add("秒");
            unitCombo.Items.Add("分钟");
            unitCombo.SelectedIndex = (svc.CheckIntervalSeconds > 0 && svc.CheckIntervalSeconds % 60 == 0) ? 1 : 0;
            customRow.Children.Add(unitCombo);
            var applyBtn = MakeSecondaryButton("应用", 10, 4);
            applyBtn.Click += (s, e) =>
            {
                if (!int.TryParse(numBox.Text.Trim(), out int val) || val < 0) { ShowToast("请输入正整数（0 表示关闭）", true); return; }
                int secs = unitCombo.SelectedIndex == 1 ? val * 60 : val;
                if (secs > 0 && secs < 5) { ShowToast("最短间隔为 5 秒", true); return; }
                svc.SetCheckIntervalSeconds(secs);
                ShowToast($"检查间隔已更新为：{FormatInterval(secs)}");
            };
            customRow.Children.Add(applyBtn);
            intInner.Children.Add(customRow);
            stack.Children.Add(WrapCard(intInner, 15, new Thickness(0, 0, 0, 12)));

            // Triggers & Autostart Card
            var trigInner = new StackPanel();
            trigInner.Children.Add(new TextBlock { Text = "自动连接时机", FontSize = 13.5, FontWeight = FontWeights.SemiBold, Foreground = TextPrimary, Margin = new Thickness(0, 0, 0, 10) });

            trigInner.Children.Add(MakeToggleRow("切换 Wi-Fi 时自动连", "刚连上校园网时自动帮你登录", svc.CheckOnNetworkChange, v => svc.SetCheckOnNetworkChange(v)));
            trigInner.Children.Add(new Border { Height = 1, Background = BorderBrushSoft, Margin = new Thickness(0, 10, 0, 10) });
            trigInner.Children.Add(MakeToggleRow("系统从休眠唤醒时自动连", "合盖或休眠唤醒后马上恢复网络", svc.CheckOnWake, v => svc.SetCheckOnWake(v)));
            trigInner.Children.Add(new Border { Height = 1, Background = BorderBrushSoft, Margin = new Thickness(0, 10, 0, 10) });

            trigInner.Children.Add(MakeToggleRow("每天固定时间自动连", "适合凌晨会自动断网的宿舍区", svc.DailyScheduleEnabled,
                v => svc.SetDailySchedule(v, svc.DailyScheduleHour, svc.DailyScheduleMinute, svc.DailyScheduleForceRelogin)));

            if (svc.DailyScheduleEnabled)
            {
                var dRow = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 8, 0, 0) };
                var hBox = MakeTextBox("05", svc.DailyScheduleHour.ToString("D2")); hBox.Width = 42;
                var mBox = MakeTextBox("00", svc.DailyScheduleMinute.ToString("D2")); mBox.Width = 42;
                var forceChk = new CheckBox { Content = "先断开再重连", IsChecked = svc.DailyScheduleForceRelogin, FontSize = 11.5, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(10, 0, 8, 0) };
                var saveTimeBtn = MakeSecondaryButton("设定", 8, 3);
                saveTimeBtn.Click += (s, e) =>
                {
                    if (int.TryParse(hBox.Text, out int h) && int.TryParse(mBox.Text, out int m) && h >= 0 && h <= 23 && m >= 0 && m <= 59)
                    {
                        svc.SetDailySchedule(true, h, m, forceChk.IsChecked == true);
                        ShowToast($"每日定时已设为 {h:D2}:{m:D2}");
                    }
                    else ShowToast("请输入有效时间（00:00 - 23:59）", true);
                };
                dRow.Children.Add(hBox);
                dRow.Children.Add(new TextBlock { Text = " : ", VerticalAlignment = VerticalAlignment.Center });
                dRow.Children.Add(mBox);
                dRow.Children.Add(forceChk);
                dRow.Children.Add(saveTimeBtn);
                trigInner.Children.Add(dRow);
            }

            trigInner.Children.Add(new Border { Height = 1, Background = BorderBrushSoft, Margin = new Thickness(0, 10, 0, 10) });
            trigInner.Children.Add(MakeToggleRow("开机自动启动", "静默留在右下角系统托盘，关掉窗口即释放界面内存", svc.LaunchAtLogin, v =>
            {
                var err = svc.SetLaunchAtLogin(v);
                ShowToast(err ?? (v ? "已开启开机自动启动" : "已关闭开机自动启动"), err != null);
            }));
            stack.Children.Add(WrapCard(trigInner, 15, new Thickness(0, 0, 0, 12)));

            // Logs shortcut card
            var logRow = new DockPanel();
            var logBtn = MakeSecondaryButton($"查看记录 ({svc.Logs.Count})", 10, 5);
            logBtn.Click += (s, e) => OpenLogsDialog();
            DockPanel.SetDock(logBtn, Dock.Right);
            logRow.Children.Add(logBtn);
            var logInfo = new StackPanel();
            logInfo.Children.Add(new TextBlock { Text = "连接记录", FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = TextPrimary });
            logInfo.Children.Add(new TextBlock { Text = "仅在排查连不上网时查看，密码永不记录", FontSize = 11, Foreground = TextSecondary });
            logRow.Children.Add(logInfo);
            stack.Children.Add(WrapCard(logRow, 14, new Thickness(0, 0, 0, 10)));

            stack.Children.Add(new TextBlock
            {
                Text = "AutoNet v1.0.0 · 密码经 Windows DPAPI 本机加密，零广告零上传",
                FontSize = 10.5,
                Foreground = TextSecondary,
                HorizontalAlignment = HorizontalAlignment.Center
            });

            return new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = stack };
        }

        // MARK: - Dialogs (Profile Editor / Share Import / Logs)

        private void OpenProfileEditor(NetworkProfile draft, bool isNew)
        {
            var dlg = new Window
            {
                Title = isNew ? "添加校园网" : "编辑网络",
                Width = 420,
                Height = 500,
                ResizeMode = ResizeMode.NoResize,
                WindowStartupLocation = WindowStartupLocation.CenterOwner,
                Owner = this,
                Background = CanvasBrush,
                FontFamily = FontFamily
            };

            bool hasPwd = CredentialStore.Shared.HasPassword(draft.id);
            var body = new StackPanel { Margin = new Thickness(16) };
            var hintBlock = new TextBlock { FontSize = 11.5, Foreground = BrandBrush, TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed, Margin = new Thickness(0, 0, 0, 10) };
            body.Children.Add(hintBlock);

            var nameBox = MakeTextBox("比如：宿舍网 / 教学楼 / 实验室", draft.name);
            body.Children.Add(MakeLabeled("给它起个名字", nameBox));

            var urlRow = new DockPanel();
            var detectBtn = MakeSecondaryButton("自动识别", 10, 5);
            detectBtn.Margin = new Thickness(6, 0, 0, 0);
            var urlBox = MakeTextBox("比如：172.30.255.42", draft.portalURL);
            DockPanel.SetDock(detectBtn, Dock.Right);
            urlRow.Children.Add(detectBtn);
            urlRow.Children.Add(urlBox);
            body.Children.Add(MakeLabeled("登录页网址（粘浏览器里的，或点自动识别）", urlRow));

            var userBox = MakeTextBox("你的学号 / 校园卡号", draft.username);
            body.Children.Add(MakeLabeled("账号", userBox));

            var passBox = new PasswordBox { Padding = new Thickness(8, 6, 8, 6), FontSize = 12.5, BorderBrush = BorderBrushSoft };
            body.Children.Add(MakeLabeled(hasPwd ? "密码（留空则保留原密码）" : "密码（Windows 本机加密保存）", passBox));

            // Collapsible advanced section
            var advExp = new Expander
            {
                Header = "高级选项（连不上时再改，平时不用管）",
                FontSize = 11.5,
                Foreground = TextSecondary,
                Margin = new Thickness(0, 6, 0, 12)
            };
            var advStack = new StackPanel { Margin = new Thickness(0, 8, 0, 0) };
            var protoCombo = new ComboBox { FontSize = 12, Margin = new Thickness(0, 0, 0, 6) };
            foreach (var (id, disp) in PortalProtocolIds.All)
                protoCombo.Items.Add(new ComboBoxItem { Content = disp, Tag = id });
            protoCombo.SelectedIndex = Math.Max(0, Array.FindIndex(PortalProtocolIds.All, x => x.Id == draft.protocolType));
            advStack.Children.Add(MakeLabeled("认证方式", protoCombo));

            var ssidBox = MakeTextBox("留空自动匹配", draft.ssid);
            var ssidRow = new DockPanel();
            var curSsidBtn = MakeSecondaryButton("当前", 8, 4);
            curSsidBtn.Margin = new Thickness(6, 0, 0, 0);
            curSsidBtn.Click += (s, e) => { var cur = PortalClient.GetCurrentWiFiSsid(); if (!string.IsNullOrEmpty(cur)) ssidBox.Text = cur; };
            DockPanel.SetDock(curSsidBtn, Dock.Right);
            ssidRow.Children.Add(curSsidBtn);
            ssidRow.Children.Add(ssidBox);
            advStack.Children.Add(MakeLabeled("指定 Wi-Fi", ssidRow));

            var suffixBox = MakeTextBox("可选，如 @cmcc / @unicom", draft.accountSuffix);
            advStack.Children.Add(MakeLabeled("运营商后缀", suffixBox));

            var portBox = MakeTextBox("801", draft.eportalPort.ToString());
            advStack.Children.Add(MakeLabeled("ePortal 端口 / 深澜 ac_id", portBox));
            advExp.Content = advStack;
            body.Children.Add(advExp);

            detectBtn.Click += async (s, e) =>
            {
                detectBtn.IsEnabled = false;
                var d = await PortalClient.Shared.DetectCurrentPortalAsync();
                detectBtn.IsEnabled = true;
                if (d != null)
                {
                    urlBox.Text = d.PortalURL;
                    draft.protocolType = d.ProtocolType;
                    draft.eportalPort = d.EportalPort;
                    draft.srunAcId = d.SrunAcId;
                    protoCombo.SelectedIndex = Math.Max(0, Array.FindIndex(PortalProtocolIds.All, x => x.Id == d.ProtocolType));
                    hintBlock.Text = $"✨ {d.Summary}，填好账号密码点保存就行！";
                    hintBlock.Visibility = Visibility.Visible;
                }
                else
                {
                    hintBlock.Text = "当前没检测到校园网登录页，你可以直接粘贴浏览器里的网址。";
                    hintBlock.Visibility = Visibility.Visible;
                }
            };

            Action<bool> doSave = andConnect =>
            {
                draft.name = nameBox.Text;
                draft.portalURL = urlBox.Text;
                draft.username = userBox.Text;
                draft.ssid = ssidBox.Text;
                draft.accountSuffix = suffixBox.Text;
                if (protoCombo.SelectedItem is ComboBoxItem pi && pi.Tag is string pid) draft.protocolType = pid;
                if (int.TryParse(portBox.Text.Trim(), out int portVal) && portVal > 0)
                {
                    if (draft.protocolType == PortalProtocolIds.Srun) draft.srunAcId = portVal.ToString();
                    else draft.eportalPort = portVal;
                }

                var err = MonitorService.Shared.UpsertProfile(draft, string.IsNullOrEmpty(passBox.Password) ? null : passBox.Password);
                if (err != null) { hintBlock.Text = err; hintBlock.Visibility = Visibility.Visible; return; }
                dlg.Close();
                ShowToast($"已保存「{draft.name}」");
                if (andConnect) { _currentTab = 0; RenderCurrentTab(); _ = MonitorService.Shared.ManualLoginAsync(); }
            };

            passBox.KeyDown += (s, e) => { if (e.Key == Key.Enter) doSave(true); };

            var footer = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(16, 8, 16, 14) };
            var cancelBtn = MakeSecondaryButton("取消", 12, 6); cancelBtn.Margin = new Thickness(0, 0, 6, 0); cancelBtn.Click += (s, e) => dlg.Close();
            var saveOnly = MakeSecondaryButton("仅保存", 12, 6); saveOnly.Margin = new Thickness(0, 0, 6, 0); saveOnly.Click += (s, e) => doSave(false);
            var saveGo = MakePrimaryButton("保存并连接", 14, 6); saveGo.Click += (s, e) => doSave(true);
            footer.Children.Add(cancelBtn);
            footer.Children.Add(saveOnly);
            footer.Children.Add(saveGo);

            var dock = new DockPanel();
            DockPanel.SetDock(footer, Dock.Bottom);
            dock.Children.Add(footer);
            dock.Children.Add(new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = body });
            dlg.Content = dock;
            dlg.ShowDialog();
        }

        private void OpenImportDialog()
        {
            var dlg = new Window
            {
                Title = "导入同学分享的网络",
                Width = 400,
                Height = 250,
                ResizeMode = ResizeMode.NoResize,
                WindowStartupLocation = WindowStartupLocation.CenterOwner,
                Owner = this,
                Background = CanvasBrush,
                FontFamily = FontFamily
            };
            var stack = new StackPanel { Margin = new Thickness(16) };
            stack.Children.Add(new TextBlock { Text = "粘贴 autonet://share/v1/... 分享码，导入后只需填你自己的账号密码：", FontSize = 11.5, Foreground = TextSecondary, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 8) });
            var box = new TextBox { Height = 84, TextWrapping = TextWrapping.Wrap, AcceptsReturn = true, Padding = new Thickness(6), FontFamily = new FontFamily("Consolas"), FontSize = 11.5 };
            if (Clipboard.ContainsText() && Clipboard.GetText().Trim().StartsWith("autonet://share/v1/"))
                box.Text = Clipboard.GetText().Trim();
            stack.Children.Add(box);

            var errTxt = new TextBlock { FontSize = 11.5, Foreground = DangerBrush, Margin = new Thickness(0, 6, 0, 0) };
            stack.Children.Add(errTxt);

            var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 10, 0, 0) };
            var cancel = MakeSecondaryButton("取消", 12, 5); cancel.Margin = new Thickness(0, 0, 6, 0); cancel.Click += (s, e) => dlg.Close();
            var next = MakePrimaryButton("下一步", 14, 5);
            next.Click += (s, e) =>
            {
                var imported = NetworkProfile.ImportFromShareCode(box.Text);
                if (imported == null) { errTxt.Text = "分享码格式不太对，请确认完整复制。"; return; }
                dlg.Close();
                OpenProfileEditor(imported, true);
            };
            row.Children.Add(cancel); row.Children.Add(next);
            stack.Children.Add(row);
            dlg.Content = stack;
            dlg.ShowDialog();
        }

        private void OpenLogsDialog()
        {
            var dlg = new Window
            {
                Title = "最近连接记录",
                Width = 460,
                Height = 380,
                WindowStartupLocation = WindowStartupLocation.CenterOwner,
                Owner = this,
                Background = CanvasBrush,
                FontFamily = FontFamily
            };
            var dock = new DockPanel();
            var top = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(12, 10, 12, 8) };
            var copy = MakeSecondaryButton("复制", 10, 4); copy.Margin = new Thickness(0, 0, 6, 0);
            copy.Click += (s, e) =>
            {
                var lines = MonitorService.Shared.Logs.Select(l => $"[{l.TimeString}] {l.Message}");
                Clipboard.SetText(string.Join("\r\n", lines));
                ShowToast("已复制连接记录");
            };
            var clr = MakeSecondaryButton("清空", 10, 4); clr.Margin = new Thickness(0, 0, 6, 0);
            clr.Click += (s, e) => { MonitorService.Shared.ClearLogs(); dlg.Close(); };
            var close = MakePrimaryButton("完成", 12, 4); close.Click += (s, e) => dlg.Close();
            top.Children.Add(copy); top.Children.Add(clr); top.Children.Add(close);
            DockPanel.SetDock(top, Dock.Top);
            dock.Children.Add(top);

            var box = new TextBox
            {
                IsReadOnly = true,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                TextWrapping = TextWrapping.Wrap,
                FontFamily = new FontFamily("Consolas, Microsoft YaHei UI"),
                FontSize = 11.5,
                Margin = new Thickness(12, 0, 12, 12),
                Padding = new Thickness(8),
                Text = string.Join("\r\n", MonitorService.Shared.Logs.Select(l => $"[{l.TimeString}] {l.Message}"))
            };
            dock.Children.Add(box);
            dlg.Content = dock;
            dlg.ShowDialog();
        }

        // MARK: - UI Factory Helpers

        private Border WrapCard(UIElement child, double pad, Thickness margin, Brush accentBorder = null) =>
            new Border
            {
                Background = CardBrush,
                BorderBrush = accentBorder ?? BorderBrushSoft,
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(14),
                Padding = new Thickness(pad),
                Margin = margin,
                Child = child
            };

        private Button MakePrimaryButton(string text, double padH = 14, double padV = 9) =>
            new Button
            {
                Content = text,
                FontSize = 13,
                FontWeight = FontWeights.SemiBold,
                Foreground = Brushes.White,
                Background = BrandBrush,
                BorderThickness = new Thickness(0),
                Padding = new Thickness(padH, padV, padH, padV),
                Cursor = Cursors.Hand,
                Style = CreateRoundedButtonStyle(9)
            };

        private Button MakeSecondaryButton(string text, double padH, double padV, Brush fg = null) =>
            new Button
            {
                Content = text,
                FontSize = 12,
                Foreground = fg ?? TextPrimary,
                Background = SubtlePill,
                BorderThickness = new Thickness(0),
                Padding = new Thickness(padH, padV, padH, padV),
                Cursor = Cursors.Hand,
                Style = CreateRoundedButtonStyle(8)
            };

        private static Style CreateRoundedButtonStyle(double radius)
        {
            var style = new Style(typeof(Button));
            var template = new ControlTemplate(typeof(Button));
            var border = new FrameworkElementFactory(typeof(Border));
            border.SetBinding(Border.BackgroundProperty, new System.Windows.Data.Binding("Background") { RelativeSource = System.Windows.Data.RelativeSource.TemplatedParent });
            border.SetBinding(Border.PaddingProperty, new System.Windows.Data.Binding("Padding") { RelativeSource = System.Windows.Data.RelativeSource.TemplatedParent });
            border.SetValue(Border.CornerRadiusProperty, new CornerRadius(radius));
            var presenter = new FrameworkElementFactory(typeof(ContentPresenter));
            presenter.SetValue(HorizontalAlignmentProperty, HorizontalAlignment.Center);
            presenter.SetValue(VerticalAlignmentProperty, VerticalAlignment.Center);
            border.AppendChild(presenter);
            template.VisualTree = border;
            style.Setters.Add(new Setter(TemplateProperty, template));
            return style;
        }

        private TextBox MakeTextBox(string placeholder, string initial) =>
            new TextBox
            {
                Text = initial ?? "",
                FontSize = 12.5,
                Padding = new Thickness(8, 6, 8, 6),
                BorderBrush = BorderBrushSoft,
                ToolTip = placeholder
            };

        private UIElement MakeLabeled(string label, UIElement field)
        {
            var s = new StackPanel { Margin = new Thickness(0, 0, 0, 10) };
            s.Children.Add(new TextBlock { Text = label, FontSize = 11.5, Foreground = TextSecondary, Margin = new Thickness(0, 0, 0, 4) });
            s.Children.Add(field);
            return s;
        }

        private UIElement MakeToggleRow(string title, string sub, bool value, Action<bool> onChanged)
        {
            var row = new DockPanel();
            var chk = new CheckBox { IsChecked = value, VerticalAlignment = VerticalAlignment.Center };
            chk.Click += (s, e) => onChanged(chk.IsChecked == true);
            DockPanel.SetDock(chk, Dock.Right);
            row.Children.Add(chk);
            var txt = new StackPanel();
            txt.Children.Add(new TextBlock { Text = title, FontSize = 12.5, FontWeight = FontWeights.Medium, Foreground = TextPrimary });
            txt.Children.Add(new TextBlock { Text = sub, FontSize = 11, Foreground = TextSecondary });
            row.Children.Add(txt);
            return row;
        }

        private static SolidColorBrush GetStatusBrush(ConnectionStateKind state) => state switch
        {
            ConnectionStateKind.Online => OnlineBrush,
            ConnectionStateKind.LoginRequired => WarnBrush,
            ConnectionStateKind.LoggingIn => BrandBrush,
            ConnectionStateKind.Checking => BrandBrush,
            ConnectionStateKind.Error => DangerBrush,
            _ => TextSecondary
        };

        private static string FriendlyHeadline(MonitorService svc) => svc.State switch
        {
            ConnectionStateKind.Online => "已连上网络",
            ConnectionStateKind.LoginRequired => "尚未登录校园网",
            ConnectionStateKind.LoggingIn => "正在帮你连接...",
            ConnectionStateKind.Checking => "正在检查网络...",
            ConnectionStateKind.Unreachable => "当前不是校园网",
            ConnectionStateKind.Error => "没能连上网络",
            _ => "正在检查网络..."
        };

        private static string FriendlySubtitle(MonitorService svc) => svc.State switch
        {
            ConnectionStateKind.Online => (svc.NextCheckCountdown.HasValue && svc.AutoReconnectEnabled && svc.CheckIntervalSeconds > 0)
                ? $"网络正常，{svc.NextCheckCountdown.Value} 秒后自动再检查一次"
                : (svc.AutoReconnectEnabled ? "网络正常，AutoNet 正在后台帮你守着" : "网络正常"),
            ConnectionStateKind.LoginRequired => svc.HasCredentials(svc.ActiveProfile)
                ? "点一下按钮，马上帮你自动登录"
                : "填一次账号密码，以后断网自动帮你连",
            ConnectionStateKind.LoggingIn => "正在自动完成登录，稍等一秒就好",
            ConnectionStateKind.Unreachable => svc.InternetReachable == true ? "当前处于普通 Wi-Fi，已可以直接上网" : "还没连上校园网 Wi-Fi 或网线",
            ConnectionStateKind.Error => string.IsNullOrEmpty(svc.ErrorMessage) ? "请检查账号密码或网络状态" : svc.ErrorMessage,
            _ => "马上确认当前网络是否需要登录"
        };

        private static string FormatInterval(int sec)
        {
            if (sec <= 0) return "不定时检查（仅切网/唤醒时）";
            if (sec % 3600 == 0) return $"每 {sec / 3600} 小时";
            if (sec % 60 == 0) return $"每 {sec / 60} 分钟";
            return $"每 {sec} 秒";
        }
    }
}
