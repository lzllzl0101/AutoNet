using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Web.Script.Serialization;

namespace AutoNet.Services
{
    /// <summary>
    /// Encrypts per-profile passwords using Windows DPAPI (CurrentUser scope).
    /// Plaintext passwords never touch disk and cannot be decrypted by other Windows accounts or machines.
    /// </summary>
    public sealed class CredentialStore
    {
        public static readonly CredentialStore Shared = new CredentialStore();

        private static readonly byte[] Entropy = Encoding.UTF8.GetBytes("app.autonet.win.dpapi.v1");
        private readonly string _vaultPath;
        private readonly object _lock = new object();

        private CredentialStore()
        {
            var dir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "AutoNet"
            );
            Directory.CreateDirectory(dir);
            _vaultPath = Path.Combine(dir, "vault.dat");
        }

        private Dictionary<string, string> ReadVaultLocked()
        {
            if (!File.Exists(_vaultPath))
                return new Dictionary<string, string>();
            try
            {
                var text = File.ReadAllText(_vaultPath, Encoding.UTF8);
                var dict = new JavaScriptSerializer().Deserialize<Dictionary<string, string>>(text);
                return dict ?? new Dictionary<string, string>();
            }
            catch
            {
                return new Dictionary<string, string>();
            }
        }

        private void WriteVaultLocked(Dictionary<string, string> dict)
        {
            var json = new JavaScriptSerializer().Serialize(dict);
            var tmp = _vaultPath + ".tmp";
            File.WriteAllText(tmp, json, Encoding.UTF8);
            if (File.Exists(_vaultPath)) File.Delete(_vaultPath);
            File.Move(tmp, _vaultPath);
        }

        public void SavePassword(string profileId, string password)
        {
            if (string.IsNullOrEmpty(profileId) || string.IsNullOrEmpty(password)) return;
            var plain = Encoding.UTF8.GetBytes(password);
            var cipher = ProtectedData.Protect(plain, Entropy, DataProtectionScope.CurrentUser);
            var encoded = Convert.ToBase64String(cipher);

            lock (_lock)
            {
                var vault = ReadVaultLocked();
                vault[profileId] = encoded;
                WriteVaultLocked(vault);
            }
        }

        public string LoadPassword(string profileId)
        {
            if (string.IsNullOrEmpty(profileId)) return null;
            string encoded;
            lock (_lock)
            {
                var vault = ReadVaultLocked();
                if (!vault.TryGetValue(profileId, out encoded) || string.IsNullOrEmpty(encoded))
                    return null;
            }

            try
            {
                var cipher = Convert.FromBase64String(encoded);
                var plain = ProtectedData.Unprotect(cipher, Entropy, DataProtectionScope.CurrentUser);
                var pwd = Encoding.UTF8.GetString(plain);
                return string.IsNullOrEmpty(pwd) ? null : pwd;
            }
            catch
            {
                return null;
            }
        }

        public bool HasPassword(string profileId)
        {
            if (string.IsNullOrEmpty(profileId)) return false;
            lock (_lock)
            {
                var vault = ReadVaultLocked();
                return vault.TryGetValue(profileId, out var encoded) && !string.IsNullOrEmpty(encoded);
            }
        }

        public void DeletePassword(string profileId)
        {
            if (string.IsNullOrEmpty(profileId)) return;
            lock (_lock)
            {
                var vault = ReadVaultLocked();
                if (vault.Remove(profileId))
                    WriteVaultLocked(vault);
            }
        }
    }
}
