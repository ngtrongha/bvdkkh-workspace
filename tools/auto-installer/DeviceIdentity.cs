// Copyright (c) 2026 BVDKKH Workspace. All rights reserved.

using System;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace BVDKKH.Workspace.AutoInstaller
{
    static class DeviceIdentity
    {
        public const string LegacyExePath = @"C:\Program Files\BVDKKH-Remote\BVDKKH-Remote.exe";
        public const string LegacyDataDir = @"C:\ProgramData\BVDKKH-Remote";
        public const string CanonicalDataDir = @"C:\ProgramData\BVDKKH-Workspace";
        public const string InternalMigrateUrl = "https://10.0.2.209/api/agent/migrate-lookup";

        public static string ParseNineDigitId(string raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return null;
            var match = Regex.Match(raw.Trim(), @"\b(\d{9})\b");
            return match.Success ? match.Groups[1].Value : null;
        }

        public static string ReadMachineGuid()
        {
            try
            {
                using (var key = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Cryptography"))
                {
                    return key == null ? "" : (key.GetValue("MachineGuid") as string ?? "");
                }
            }
            catch
            {
                return "";
            }
        }

        public static string LookupIdFromLanBackend(string machineGuid, string hostname, string serverOrigin = null)
        {
            string origin = string.IsNullOrWhiteSpace(serverOrigin)
                ? Program.DefaultServerOrigin
                : serverOrigin.TrimEnd('/');
            string url = origin + "/api/agent/migrate-lookup";
            if (!Program.IsAllowedReleaseUrl(url))
                return null;

            string payload = string.Format(
                "{{\"machine_guid\":\"{0}\",\"hostname\":\"{1}\"}}",
                EscapeJson(machineGuid ?? ""),
                EscapeJson(hostname ?? "")
            );
            try
            {
                var req = (HttpWebRequest)WebRequest.Create(url);
                req.Method = "POST";
                req.ContentType = "application/json";
                req.Timeout = 2500;
                byte[] body = Encoding.UTF8.GetBytes(payload);
                req.ContentLength = body.Length;
                using (var s = req.GetRequestStream()) s.Write(body, 0, body.Length);
                using (var resp = (HttpWebResponse)req.GetResponse())
                using (var sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                {
                    string text = sr.ReadToEnd();
                    var m = Regex.Match(text, "\"device_code\"\\s*:\\s*\"(\\d{9})\"");
                    if (m.Success) return m.Groups[1].Value;
                }
            }
            catch { }
            return null;
        }

        public static string ResolveAndPersistIdentity(string dataDir, string legacyExePath, string serverOrigin = null)
        {
            Directory.CreateDirectory(dataDir);
            string idFile = Path.Combine(dataDir, "bvdkkh_identity.json");
            string existing = ReadIdFromFile(idFile);
            if (existing != null) return existing;

            string legacyFile = Path.Combine(LegacyDataDir, "bvdkkh_identity.json");
            string migrated = ReadIdFromFile(legacyFile);
            if (migrated == null && !string.IsNullOrEmpty(legacyExePath) && File.Exists(legacyExePath))
            {
                migrated = ProbeLegacyExeId(legacyExePath);
            }
            if (migrated == null)
            {
                migrated = LookupIdFromLanBackend(ReadMachineGuid(), Environment.MachineName, serverOrigin);
            }
            if (migrated != null)
            {
                string machineGuid = ReadMachineGuid();
                File.WriteAllText(
                    idFile,
                    string.Format(
                        "{{\n  \"device_code\": \"{0}\",\n  \"machine_guid\": \"{1}\"\n}}\n",
                        EscapeJson(migrated),
                        EscapeJson(machineGuid)
                    ),
                    new UTF8Encoding(false)
                );
            }
            return migrated;
        }

        private static string ReadIdFromFile(string path)
        {
            try
            {
                if (!File.Exists(path)) return null;
                string text = File.ReadAllText(path, Encoding.UTF8);
                var m = Regex.Match(text, "\"device_code\"\\s*:\\s*\"(\\d{9})\"");
                return m.Success ? m.Groups[1].Value : null;
            }
            catch
            {
                return null;
            }
        }

        private static string ProbeLegacyExeId(string exePath)
        {
            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = exePath,
                    Arguments = "--get-id",
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                    CreateNoWindow = true
                };
                using (var proc = Process.Start(psi))
                {
                    if (proc == null) return null;
                    string output = proc.StandardOutput.ReadToEnd();
                    proc.WaitForExit(5000);
                    return ParseNineDigitId(output);
                }
            }
            catch
            {
                return null;
            }
        }

        private static string EscapeJson(string s)
        {
            return s.Replace("\\", "\\\\").Replace("\"", "\\\"");
        }
    }
}
