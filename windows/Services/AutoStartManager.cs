using System;
using System.Diagnostics;
using Microsoft.Win32;

namespace AutoNet.Services
{
    public sealed class AutoStartManager
    {
        public static readonly AutoStartManager Shared = new AutoStartManager();
        private const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
        private const string ValueName = "AutoNet";

        private AutoStartManager() { }

        public bool IsEnabled
        {
            get
            {
                try
                {
                    using (var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, false))
                    {
                        var val = key?.GetValue(ValueName) as string;
                        return !string.IsNullOrWhiteSpace(val);
                    }
                }
                catch
                {
                    return false;
                }
            }
        }

        public void SetEnabled(bool enabled)
        {
            using (var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, true)
                ?? Registry.CurrentUser.CreateSubKey(RunKeyPath))
            {
                if (key == null) throw new InvalidOperationException("无法打开注册表启动项");
                if (enabled)
                {
                    var exePath = Process.GetCurrentProcess().MainModule?.FileName;
                    if (string.IsNullOrEmpty(exePath))
                        exePath = System.Reflection.Assembly.GetExecutingAssembly().Location;
                    key.SetValue(ValueName, $"\"{exePath}\" --background", RegistryValueKind.String);
                }
                else
                {
                    key.DeleteValue(ValueName, false);
                }
            }
        }
    }
}
