// Copyright (c) 2026 BVDKKH Workspace. All rights reserved.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.ServiceProcess;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace BVDKKH.Workspace.AutoInstaller
{
    static class InstalledServices
    {
        public const string CurrentName = "BVDKKH-Workspace";
        private static readonly string LegacyV14Name = Encoding.UTF8.GetString(Convert.FromBase64String("cnVzdGRlc2s="));

        static readonly string[] Names = {
            CurrentName, "BVDKKH-Remote", "BVĐKKH - Remote", "BVDKKH - Remote", "BVDKKH-Message"
        };

        static readonly string[] Executables = {
            "workspace-host.exe", "BVDKKH-Workspace.exe",
            "bvdkkh-host.exe", "bvdkkh-client.exe",
            "BVDKKH-Remote.exe", "BVĐKKH - Remote.exe", "BVDKKH - Remote.exe",
            "BVDKKH-Message.exe"
        };

        static string Executable(string imagePath)
        {
            var match = Regex.Match(imagePath ?? "", @"^\s*(?:""([^""]+)""|(.+?\.exe)(?=\s|$))", RegexOptions.IgnoreCase);
            return match.Groups[1].Success ? match.Groups[1].Value : match.Groups[2].Value;
        }

        internal static bool IsRelated(string name, string imagePath)
        {
            if (string.Equals(name, LegacyV14Name, StringComparison.OrdinalIgnoreCase)) return true;
            foreach (string known in Names)
                if (string.Equals(name, known, StringComparison.OrdinalIgnoreCase)) return true;
            string executable = Path.GetFileName(Executable(imagePath));
            foreach (string known in Executables)
                if (string.Equals(executable, known, StringComparison.OrdinalIgnoreCase)) return true;
            if (!string.IsNullOrEmpty(executable) &&
                executable.StartsWith(LegacyV14Name, StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }

        static Dictionary<string, string> FindRelated()
        {
            var services = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            using (var root = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services"))
            {
                if (root == null) return services;
                foreach (string name in root.GetSubKeyNames())
                {
                    using (var key = root.OpenSubKey(name))
                    {
                        if (key == null) continue;
                        string imagePath = key.GetValue("ImagePath") as string;
                        if (IsRelated(name, imagePath)) services[name] = imagePath ?? "";
                    }
                }
            }
            return services;
        }

        public static void Cleanup()
        {
            Cleanup(FindRelated().Keys, name => RunSc("config", name), Stop, name => RunSc("delete", name));
        }

        internal static void Cleanup(IEnumerable<string> names, Action<string> disable, Action<string> stop, Action<string> delete)
        {
            foreach (string name in names)
            {
                bool legacy = !string.Equals(name, CurrentName, StringComparison.OrdinalIgnoreCase);
                if (legacy) disable(name);
                stop(name);
                if (legacy) delete(name);
            }
        }

        public static bool ServiceExists(string serviceName)
        {
            try
            {
                using (var svc = new ServiceController(serviceName))
                {
                    var status = svc.Status;
                    return true;
                }
            }
            catch
            {
                return false;
            }
        }

        public static bool IsServiceRunning(string serviceName)
        {
            try
            {
                using (var svc = new ServiceController(serviceName))
                {
                    return svc.Status == ServiceControllerStatus.Running;
                }
            }
            catch
            {
                return false;
            }
        }

        private static void Stop(string name)
        {
            try
            {
                using (var svc = new ServiceController(name))
                {
                    if (svc.Status != ServiceControllerStatus.Stopped && svc.Status != ServiceControllerStatus.StopPending)
                    {
                        svc.Stop();
                        svc.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(15));
                    }
                }
            }
            catch { }
        }

        private static void RunSc(string action, string name)
        {
            string args = action == "config"
                ? string.Format("config \"{0}\" start= disabled", name)
                : string.Format("delete \"{0}\"", name);
            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "sc.exe"),
                    Arguments = args,
                    UseShellExecute = false,
                    CreateNoWindow = true
                };
                using (var p = Process.Start(psi))
                {
                    if (p != null) p.WaitForExit(10000);
                }
            }
            catch { }
        }
    }
}
