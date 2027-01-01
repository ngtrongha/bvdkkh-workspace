// Copyright (c) 2026 BVDKKH Workspace. All rights reserved.
// Project: BVDKKH Workspace Air-Gapped LAN Auto-Installer (Windows 10/11 x64 only)

using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

namespace BVDKKH.Workspace.AutoInstaller
{
    static class Program
    {
        public const string DefaultLanShare = @"\\172.16.2.9\chuongtrinhtest\_BVDKKHWorkspace";
        public const string DefaultServerOrigin = "https://10.0.2.209";
        public const string DefaultServerIp = "10.0.2.209";
        public const string CanonicalInternalDomain = "workspace.bvdkkh.local";
        public const string ManagedHostsMarker = "# BVDKKH-Workspace-Managed";
        public const string LanManifestUrl = DefaultServerOrigin + "/api/v1/releases/latest";
        public const string CanonicalInstallSubdir = "BVDKKH-Workspace";
        public const string CanonicalDataDir = @"C:\ProgramData\BVDKKH-Workspace";
        public const string CanonicalHostExe = "workspace-host.exe";
        public const string CanonicalClientExe = "BVDKKH-Workspace.exe";
        public const string DefaultAppVersion = "1.0.2";
        public const string CanonicalPackageName = "bvdkkh-workspace-win10-x64.zip";

        private const uint DETACHED_PROCESS = 0x00000008;
        private const uint CREATE_BREAKAWAY_FROM_JOB = 0x01000000;
        private const string UpgradeTaskName = "BVDKKH-Workspace-Upgrade-Once";

        [DllImport("shell32.dll")]
        private static extern void SHChangeNotify(int wEventId, uint uFlags, IntPtr dwItem1, IntPtr dwItem2);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr hObject);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool CreateProcessW(
            string lpApplicationName,
            StringBuilder lpCommandLine,
            IntPtr lpProcessAttributes,
            IntPtr lpThreadAttributes,
            bool bInheritHandles,
            uint dwCreationFlags,
            IntPtr lpEnvironment,
            string lpCurrentDirectory,
            ref STARTUPINFO lpStartupInfo,
            out PROCESS_INFORMATION lpProcessInformation);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct STARTUPINFO
        {
            public int cb;
            public string lpReserved;
            public string lpDesktop;
            public string lpTitle;
            public int dwX, dwY, dwXSize, dwYSize;
            public int dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
            public short wShowWindow, cbReserved2;
            public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct PROCESS_INFORMATION
        {
            public IntPtr hProcess;
            public IntPtr hThread;
            public int dwProcessId;
            public int dwThreadId;
        }

        private static void Log(string msg)
        {
            try
            {
                Directory.CreateDirectory(CanonicalDataDir);
                string line = string.Format("[{0:yyyy-MM-dd HH:mm:ss.fff}Z] {1}\r\n", DateTime.UtcNow, msg);
                File.AppendAllText(Path.Combine(CanonicalDataDir, "install.log"), line, new UTF8Encoding(false));
            }
            catch { }
        }

        [STAThread]
        static void Main(string[] args)
        {
            ServicePointManager.SecurityProtocol = (SecurityProtocolType)3072 | SecurityProtocolType.Tls12;

            bool silent = false;
            bool fromJob = false;
            bool detachedWorker = false;
            string sourceDir = null;
            string serverUrl = null;
            string manifestPubKey = Environment.GetEnvironmentVariable("WORKSPACE_UPDATE_PUBKEY_B64");
            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i];
                if (string.Equals(a, "--silent", StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(a, "-s", StringComparison.OrdinalIgnoreCase))
                    silent = true;
                else if (string.Equals(a, "--from-job", StringComparison.OrdinalIgnoreCase))
                    fromJob = true;
                else if (string.Equals(a, "--detached-worker", StringComparison.OrdinalIgnoreCase))
                    detachedWorker = true;
                else if (string.Equals(a, "--source-dir", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                    sourceDir = args[++i];
                else if (string.Equals(a, "--manifest-pubkey", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                    manifestPubKey = args[++i];
                else if (string.Equals(a, "--server-url", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                    serverUrl = args[++i];
            }

            if (fromJob && !detachedWorker)
            {
                // Fail fast on Win7 / 32-bit BEFORE detaching or touching legacy services.
                AssertSupportedPlatform(Environment.OSVersion.Version.Major, Environment.Is64BitOperatingSystem);
                Log("Starting --from-job launcher (pid=" + Process.GetCurrentProcess().Id + ")");
                string stagingDir = Path.Combine(CanonicalDataDir, "staging");
                HardenDirectoryAcl(stagingDir, false);
                string stagedExe = Path.Combine(stagingDir, "BVDKKH-Workspace-AutoInstall.exe");
                string selfExe = Process.GetCurrentProcess().MainModule.FileName;
                File.Copy(selfExe, stagedExe, true);
                string workerArgs = BuildDetachedWorkerArgs(sourceDir, manifestPubKey, serverUrl);
                if (!SpawnDetachedWorker(stagedExe, workerArgs))
                {
                    Log("ERROR: SpawnDetachedWorker failed");
                    throw new InvalidOperationException("Không thể tách tiến trình nâng cấp khỏi Job của agent cũ.");
                }
                Log("Spawned detached worker: " + stagedExe + " " + workerArgs);
                Thread.Sleep(200);
                return;
            }

            if (detachedWorker)
            {
                try
                {
                    Log("Detached worker started (pid=" + Process.GetCurrentProcess().Id + "), waiting 3000ms...");
                    Thread.Sleep(3000);
                    RunInstallation(msg => Log(msg), sourceDir, manifestPubKey, serverUrl);
                }
                catch (Exception ex)
                {
                    Log("FATAL: " + ex);
                    Environment.ExitCode = 1;
                }
                finally
                {
                    DeleteUpgradeTaskBestEffort();
                }
                return;
            }

            if (silent)
            {
                try
                {
                    Log("Silent install started (pid=" + Process.GetCurrentProcess().Id + ")");
                    RunInstallation(msg => Log(msg), sourceDir, manifestPubKey, serverUrl);
                }
                catch (Exception ex)
                {
                    Log("FATAL: " + ex);
                    Environment.ExitCode = 1;
                }
                return;
            }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            using (var form = new Form())
            {
                form.Text = "BVDKKH Workspace Auto-Installer v" + DefaultAppVersion;
                form.Size = new Size(460, 170);
                form.StartPosition = FormStartPosition.CenterScreen;
                form.FormBorderStyle = FormBorderStyle.FixedDialog;
                form.MaximizeBox = false;
                form.BackColor = Color.FromArgb(11, 15, 25);
                form.ForeColor = Color.FromArgb(248, 250, 252);

                var label = new Label
                {
                    Text = "Đang chuẩn bị cài đặt BVDKKH Workspace (Windows 10/11 x64)...",
                    Dock = DockStyle.Fill,
                    TextAlign = ContentAlignment.MiddleCenter,
                    Font = new Font("Segoe UI", 10F)
                };
                form.Controls.Add(label);

                form.Shown += (s, e) =>
                {
                    var worker = new Thread(() =>
                    {
                        try
                        {
                            RunInstallation(status =>
                            {
                                if (!form.IsDisposed)
                                    form.BeginInvoke((Action)(() => label.Text = status));
                            }, sourceDir, manifestPubKey, serverUrl, true);
                            if (!form.IsDisposed)
                                form.BeginInvoke((Action)(() => form.Close()));
                        }
                        catch (Exception ex)
                        {
                            Log("FATAL (GUI): " + ex);
                            if (!form.IsDisposed)
                                form.BeginInvoke((Action)(() =>
                                {
                                    MessageBox.Show("Lỗi cài đặt: " + ex.Message, "BVDKKH Workspace", MessageBoxButtons.OK, MessageBoxIcon.Error);
                                    form.Close();
                                }));
                        }
                    });
                    worker.IsBackground = true;
                    worker.Start();
                };

                Application.Run(form);
            }
        }

        public static void AssertSupportedPlatform(int majorOsVersion, bool is64Bit)
        {
            if (majorOsVersion < 10)
                throw new PlatformNotSupportedException("BVDKKH Workspace chỉ hỗ trợ Windows 10/11 x64.");
            if (!is64Bit)
                throw new PlatformNotSupportedException("BVDKKH Workspace yêu cầu hệ điều hành 64-bit (x64).");
        }

        public static string SelectPackageName(bool is64Bit)
        {
            if (!is64Bit)
                throw new PlatformNotSupportedException("BVDKKH Workspace chỉ phát hành gói Windows 10/11 x64.");
            return CanonicalPackageName;
        }

        public static bool IsPrivateLanIpv4(IPAddress ip)
        {
            if (ip == null || ip.AddressFamily != System.Net.Sockets.AddressFamily.InterNetwork)
                return false;
            byte[] b = ip.GetAddressBytes();
            if (b.Length != 4) return false;
            return b[0] == 10 ||
                   (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
                   (b[0] == 192 && b[1] == 168);
        }

        public static bool IsAllowedInternalDomain(string domain)
        {
            if (string.IsNullOrWhiteSpace(domain)) return false;
            if (domain.IndexOf('\r') >= 0 || domain.IndexOf('\n') >= 0) return false;
            string trimmed = domain.Trim();
            if (trimmed.Equals(CanonicalInternalDomain, StringComparison.OrdinalIgnoreCase))
                return true;
            return Regex.IsMatch(trimmed, "^[a-zA-Z0-9-]+(\\.[a-zA-Z0-9-]+)*\\.bvdkkh\\.local$", RegexOptions.IgnoreCase);
        }

        public static string ResolveHostsTargetIp(string serverOrigin)
        {
            string validated = NormalizeAndValidateServerOrigin(serverOrigin);
            if (validated == null) return null;
            Uri uri = new Uri(validated);
            IPAddress ip;
            if (IPAddress.TryParse(uri.Host, out ip))
                return IsPrivateLanIpv4(ip) ? ip.ToString() : null;
            if (IsAllowedInternalDomain(uri.Host))
                return DefaultServerIp;
            return null;
        }

        public static void EnsureManagedHostsEntry(string hostsFilePath, string ipAddress, string domain = CanonicalInternalDomain)
        {
            if (string.IsNullOrWhiteSpace(hostsFilePath))
                throw new ArgumentException("Hosts file path cannot be empty.", "hostsFilePath");
            IPAddress ip;
            if (!IPAddress.TryParse(ipAddress, out ip) || !IsPrivateLanIpv4(ip))
                throw new ArgumentException("Hosts target IP must be an RFC1918 private IPv4 address: " + ipAddress, "ipAddress");
            if (!IsAllowedInternalDomain(domain))
                throw new ArgumentException("Hosts domain must be *.bvdkkh.local: " + domain, "domain");

            var utf8NoBom = new UTF8Encoding(false);
            var kept = new System.Collections.Generic.List<string>();
            if (File.Exists(hostsFilePath))
            {
                string existing = File.ReadAllText(hostsFilePath, utf8NoBom);
                string[] lines = existing.Split(new[] { "\r\n", "\n", "\r" }, StringSplitOptions.None);
                foreach (string line in lines)
                {
                    if (line.IndexOf(ManagedHostsMarker, StringComparison.OrdinalIgnoreCase) >= 0)
                        continue;
                    kept.Add(line);
                }
                while (kept.Count > 0 && string.IsNullOrWhiteSpace(kept[kept.Count - 1]))
                    kept.RemoveAt(kept.Count - 1);
            }

            string canonicalDomain = domain.Trim().ToLowerInvariant();
            kept.Add(string.Format("{0} {1} {2}", ip.ToString(), canonicalDomain, ManagedHostsMarker));

            string parent = Path.GetDirectoryName(hostsFilePath);
            if (!string.IsNullOrEmpty(parent))
                Directory.CreateDirectory(parent);
            File.WriteAllText(hostsFilePath, string.Join("\r\n", kept.ToArray()) + "\r\n", utf8NoBom);
        }

        public static bool IsAllowedReleaseUrl(string url)
        {
            if (string.IsNullOrWhiteSpace(url)) return false;
            Uri uri;
            if (!Uri.TryCreate(url, UriKind.Absolute, out uri)) return false;
            if (!string.Equals(uri.Scheme, "https", StringComparison.OrdinalIgnoreCase)) return false;
            if (!string.IsNullOrEmpty(uri.UserInfo) || string.IsNullOrEmpty(uri.Host)) return false;

            string host = uri.Host;
            if (host.Equals("workspace.bvdkkh.local", StringComparison.OrdinalIgnoreCase))
                return true;
            if (Regex.IsMatch(host, "^[a-zA-Z0-9-]+(\\.[a-zA-Z0-9-]+)*\\.bvdkkh\\.local$", RegexOptions.IgnoreCase))
                return true;

            IPAddress ip;
            if (IPAddress.TryParse(host, out ip))
                return IsPrivateLanIpv4(ip);

            return false;
        }

        public static string NormalizeAndValidateServerOrigin(string raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return null;
            string trimmed = raw.Trim().TrimEnd('/');
            Uri uri;
            if (!Uri.TryCreate(trimmed, UriKind.Absolute, out uri)) return null;
            if (!string.Equals(uri.Scheme, "https", StringComparison.OrdinalIgnoreCase)) return null;
            if (!string.IsNullOrEmpty(uri.UserInfo) || !string.IsNullOrEmpty(uri.Query) || !string.IsNullOrEmpty(uri.Fragment))
                return null;
            if (!string.IsNullOrEmpty(uri.AbsolutePath) && uri.AbsolutePath != "/")
                return null;
            string origin = uri.GetLeftPart(UriPartial.Authority);
            return IsAllowedReleaseUrl(origin + "/") ? origin : null;
        }

        public static bool IsSameOrigin(string expectedOrigin, string candidateUrl)
        {
            Uri expected;
            Uri candidate;
            if (!Uri.TryCreate(expectedOrigin, UriKind.Absolute, out expected)) return false;
            if (!Uri.TryCreate(candidateUrl, UriKind.Absolute, out candidate)) return false;
            return string.Equals(expected.Scheme, candidate.Scheme, StringComparison.OrdinalIgnoreCase) &&
                   string.Equals(expected.Host, candidate.Host, StringComparison.OrdinalIgnoreCase) &&
                   expected.Port == candidate.Port;
        }

        public static string ResolveServerOrigin(string cliServerUrl)
        {
            if (!string.IsNullOrWhiteSpace(cliServerUrl))
            {
                string validCli = NormalizeAndValidateServerOrigin(cliServerUrl);
                if (validCli == null)
                    throw new InvalidOperationException("Địa chỉ máy chủ LAN không hợp lệ (chỉ chấp nhận HTTPS tới mạng nội bộ hoặc *.bvdkkh.local): " + cliServerUrl);
                return validCli;
            }

            string envUrl = Environment.GetEnvironmentVariable("WORKSPACE_SERVER_URL");
            if (!string.IsNullOrWhiteSpace(envUrl))
            {
                string validEnv = NormalizeAndValidateServerOrigin(envUrl);
                if (validEnv == null)
                    throw new InvalidOperationException("Địa chỉ máy chủ LAN không hợp lệ (chỉ chấp nhận HTTPS tới mạng nội bộ hoặc *.bvdkkh.local): " + envUrl);
                return validEnv;
            }

            try
            {
                string sidecar = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "server_url.txt");
                if (File.Exists(sidecar))
                {
                    foreach (string raw in File.ReadAllLines(sidecar, Encoding.UTF8))
                    {
                        string line = raw == null ? "" : raw.Trim();
                        if (line.Length == 0 || line.StartsWith("#")) continue;
                        string validSidecar = NormalizeAndValidateServerOrigin(line);
                        if (validSidecar == null)
                            throw new InvalidOperationException("Địa chỉ máy chủ LAN trong server_url.txt không hợp lệ (chỉ chấp nhận HTTPS tới mạng nội bộ hoặc *.bvdkkh.local): " + line);
                        return validSidecar;
                    }
                }
            }
            catch (InvalidOperationException) { throw; }
            catch { }

            try
            {
                using (Stream res = System.Reflection.Assembly.GetExecutingAssembly().GetManifestResourceStream("server_url.txt"))
                {
                    if (res != null)
                    {
                        using (var sr = new StreamReader(res, Encoding.UTF8))
                        {
                            string line;
                            while ((line = sr.ReadLine()) != null)
                            {
                                string trimmed = line.Trim();
                                if (trimmed.Length == 0 || trimmed.StartsWith("#")) continue;
                                string validEmbedded = NormalizeAndValidateServerOrigin(trimmed);
                                if (validEmbedded == null)
                                    throw new InvalidOperationException("Địa chỉ máy chủ LAN nhúng không hợp lệ (chỉ chấp nhận HTTPS tới mạng nội bộ hoặc *.bvdkkh.local): " + trimmed);
                                return validEmbedded;
                            }
                        }
                    }
                }
            }
            catch (InvalidOperationException) { throw; }
            catch { }

            return DefaultServerOrigin;
        }

        public static bool VerifyLanManifestMetadata(string manifestJson, bool requireSignature)
        {
            if (string.IsNullOrWhiteSpace(manifestJson)) return false;
            bool hasVersion = Regex.IsMatch(manifestJson, "\"version\"\\s*:\\s*\"[^\"]+\"");
            bool hasSha = Regex.IsMatch(manifestJson, "\"sha256\"\\s*:\\s*\"[0-9a-fA-F]{64}\"");
            if (!hasVersion || !hasSha) return false;
            if (requireSignature)
            {
                var sigMatch = Regex.Match(manifestJson, "\"signature\"\\s*:\\s*\"([^\"]+)\"");
                if (!sigMatch.Success || string.IsNullOrWhiteSpace(sigMatch.Groups[1].Value))
                    return false;
            }
            return true;
        }

        public static int BackupDirectoryFiles(string sourceDir, string backupDir)
        {
            Directory.CreateDirectory(backupDir);
            if (!Directory.Exists(sourceDir)) return 0;
            int count = 0;
            foreach (string file in Directory.GetFiles(sourceDir))
            {
                File.Copy(file, Path.Combine(backupDir, Path.GetFileName(file)), true);
                count++;
            }
            return count;
        }

        public static int RestoreDirectoryFiles(string backupDir, string targetDir)
        {
            if (!Directory.Exists(backupDir)) return 0;
            Directory.CreateDirectory(targetDir);
            int count = 0;
            foreach (string file in Directory.GetFiles(backupDir))
            {
                File.Copy(file, Path.Combine(targetDir, Path.GetFileName(file)), true);
                count++;
            }
            return count;
        }

        public static string BuildDetachedWorkerArgs(string sourceDir, string manifestPubKey, string serverUrl = null)
        {
            var sb = new StringBuilder("--silent --detached-worker");
            if (!string.IsNullOrWhiteSpace(sourceDir))
            {
                string cleanDir = sourceDir.Replace("\"", "").Trim();
                sb.Append(" --source-dir \"").Append(cleanDir).Append("\"");
            }
            if (!string.IsNullOrWhiteSpace(manifestPubKey))
            {
                string cleanKey = manifestPubKey.Replace("\"", "").Trim();
                sb.Append(" --manifest-pubkey \"").Append(cleanKey).Append("\"");
            }
            if (!string.IsNullOrWhiteSpace(serverUrl))
            {
                string cleanUrl = serverUrl.Replace("\"", "").Trim();
                sb.Append(" --server-url \"").Append(cleanUrl).Append("\"");
            }
            return sb.ToString();
        }

        public static bool VerifyManifestEd25519WithTool(string verifierExe, string manifestPath, string publicKeyB64)
        {
            if (string.IsNullOrWhiteSpace(verifierExe) || !File.Exists(verifierExe))
                return false;
            if (string.IsNullOrWhiteSpace(manifestPath) || !File.Exists(manifestPath))
                return false;
            if (string.IsNullOrWhiteSpace(publicKeyB64))
                return false;
            try
            {
                string cleanKey = publicKeyB64.Replace("\"", "").Trim();
                var psi = new ProcessStartInfo
                {
                    FileName = verifierExe,
                    Arguments = string.Format("verify --manifest \"{0}\" --pubkey \"{1}\"", manifestPath, cleanKey),
                    UseShellExecute = false,
                    CreateNoWindow = true
                };
                using (var proc = Process.Start(psi))
                {
                    if (proc == null) return false;
                    if (!proc.WaitForExit(10000))
                    {
                        try { proc.Kill(); } catch { }
                        return false;
                    }
                    return proc.ExitCode == 0;
                }
            }
            catch
            {
                return false;
            }
        }

        private static void RunInstallation(Action<string> report, string sourceDir, string manifestPubKey, string serverUrl = null, bool launchGuiAfterInstall = false)
        {
            AssertSupportedPlatform(Environment.OSVersion.Version.Major, Environment.Is64BitOperatingSystem);
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            string serverOrigin = ResolveServerOrigin(serverUrl);
            Log("Using server origin: " + serverOrigin);

            report("Đang kiểm tra chứng chỉ nội bộ, định danh thiết bị & phân quyền dữ liệu...");
            HardenDirectoryAcl(CanonicalDataDir, true);
            InstallBundledRootCaIfVerified(baseDir, sourceDir, CanonicalDataDir);
            string hostsIp = ResolveHostsTargetIp(serverOrigin);
            if (!string.IsNullOrEmpty(hostsIp))
            {
                try
                {
                    string hostsPath = Path.Combine(Environment.SystemDirectory, @"drivers\etc\hosts");
                    EnsureManagedHostsEntry(hostsPath, hostsIp, CanonicalInternalDomain);
                    Log("Updated Windows hosts mapping: " + hostsIp + " -> " + CanonicalInternalDomain);
                }
                catch (Exception hostsEx)
                {
                    Log("WARNING: Could not update Windows hosts file: " + hostsEx.Message);
                }
            }
            string resolvedId = DeviceIdentity.ResolveAndPersistIdentity(CanonicalDataDir, DeviceIdentity.LegacyExePath, serverOrigin);
            Log("Resolved device_code=" + (resolvedId ?? "(null)"));

            string pf = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
            string targetDir = Path.Combine(pf, CanonicalInstallSubdir);
            string rollbackDir = Path.Combine(CanonicalDataDir, "rollback");
            if (Directory.Exists(rollbackDir))
            {
                try { Directory.Delete(rollbackDir, true); } catch { }
            }
            HardenDirectoryAcl(rollbackDir, false);

            report("Đang sao lưu bản cũ và dừng dịch vụ cũ...");
            BackupDirectoryFiles(targetDir, rollbackDir);
            InstalledServices.Cleanup();
            KillRelatedProcesses();
            Thread.Sleep(1500);

            Directory.CreateDirectory(targetDir);
            MigrateAndCleanLegacyDirectories(targetDir);

            string pkgName = SelectPackageName(Environment.Is64BitOperatingSystem);
            report("Đang tải & xác minh gói " + pkgName + " từ LAN...");
            string stagingDir = Path.Combine(CanonicalDataDir, "staging");
            HardenDirectoryAcl(stagingDir, false);
            string stagePath = Path.Combine(stagingDir, pkgName);
            string failureDetail;
            string resolvedVersion;
            if (!AcquirePackage(pkgName, stagePath, sourceDir, manifestPubKey, serverOrigin, out failureDetail, out resolvedVersion))
            {
                string detailSuffix = string.IsNullOrEmpty(failureDetail) ? "" : "\n\nChi tiết: " + failureDetail;
                throw new InvalidOperationException(
                    "Không thể tải hoặc xác minh SHA-256/chữ ký của gói " + pkgName +
                    detailSuffix +
                    "\n(Xem log: " + Path.Combine(CanonicalDataDir, "install.log") + ")");
            }

            report("Đang giải nén an toàn vào " + targetDir + "...");
            ExtractZipSafe(stagePath, targetDir);
            try { File.Delete(stagePath); } catch { }

            string mainHost = Path.Combine(targetDir, CanonicalHostExe);
            string mainGui = File.Exists(Path.Combine(targetDir, CanonicalClientExe))
                ? Path.Combine(targetDir, CanonicalClientExe)
                : mainHost;

            if (string.IsNullOrEmpty(resolvedVersion))
                resolvedVersion = DefaultAppVersion;

            WriteWorkspaceConfig(CanonicalDataDir, serverOrigin);
            ConfigureComFirewallRules(mainHost, mainGui);
            CleanAndCreateShortcuts(mainGui);
            RegisterSystemInstallation(targetDir, mainHost, mainGui, resolvedVersion);

            report("Đang khởi động dịch vụ BVDKKH-Workspace...");
            if (!StartAndVerifyServiceWithRollback(mainHost, rollbackDir, targetDir))
            {
                Log("ERROR: BVDKKH-Workspace service failed to reach Running within 45s; rolled back.");
                throw new InvalidOperationException("Dịch vụ mới không phản hồi sau 45 giây; đã tự động khôi phục bản cũ.");
            }

            report("Hoàn tất cài đặt BVDKKH Workspace v" + resolvedVersion + ".");
            if (launchGuiAfterInstall && File.Exists(mainGui))
            {
                try
                {
                    string explorerExe = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe");
                    if (File.Exists(explorerExe))
                    {
                        Process.Start(new ProcessStartInfo
                        {
                            FileName = explorerExe,
                            Arguments = "\"" + mainGui + "\"",
                            UseShellExecute = false
                        });
                        Log("Launched GUI in user session: " + mainGui);
                    }
                }
                catch (Exception guiEx)
                {
                    Log("WARNING: Could not auto-launch GUI after install: " + guiEx.Message);
                }
            }
        }

        public static void HardenDirectoryAcl(string path, bool allowUsersRead)
        {
            Directory.CreateDirectory(path);
            DirectorySecurity ds = Directory.GetAccessControl(path);
            ds.SetAccessRuleProtection(true, false);
            AuthorizationRuleCollection rules = ds.GetAccessRules(true, true, typeof(SecurityIdentifier));
            foreach (FileSystemAccessRule rule in rules)
            {
                ds.RemoveAccessRuleSpecific(rule);
            }
            InheritanceFlags inherit = InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit;
            ds.AddAccessRule(new FileSystemAccessRule(
                new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null),
                FileSystemRights.FullControl,
                inherit,
                PropagationFlags.None,
                AccessControlType.Allow));
            ds.AddAccessRule(new FileSystemAccessRule(
                new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null),
                FileSystemRights.FullControl,
                inherit,
                PropagationFlags.None,
                AccessControlType.Allow));
            if (allowUsersRead)
            {
                ds.AddAccessRule(new FileSystemAccessRule(
                    new SecurityIdentifier(WellKnownSidType.BuiltinUsersSid, null),
                    FileSystemRights.ReadAndExecute,
                    inherit,
                    PropagationFlags.None,
                    AccessControlType.Allow));
            }
            Directory.SetAccessControl(path, ds);
        }

        private static string ExtractExpectedSha256(string manifestText, string expectedFileName)
        {
            if (string.IsNullOrEmpty(manifestText)) return null;
            string[] lines = manifestText.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
            foreach (string raw in lines)
            {
                string line = raw == null ? "" : raw.Trim();
                if (line.Length == 0 || line.StartsWith("#")) continue;

                Match singleMatch = Regex.Match(line, "^([0-9a-fA-F]{64})$");
                if (singleMatch.Success)
                    return singleMatch.Groups[1].Value.ToLowerInvariant();

                Match m = Regex.Match(line, "^([0-9a-fA-F]{64})\\s+[*]?(.+)$");
                if (m.Success)
                {
                    string entryName = Path.GetFileName(m.Groups[2].Value.Trim());
                    if (string.Equals(entryName, expectedFileName, StringComparison.OrdinalIgnoreCase))
                        return m.Groups[1].Value.ToLowerInvariant();
                }
            }
            return null;
        }

        private static bool ConstantTimeHexEquals(string expectedHex, string actualHex)
        {
            if (string.IsNullOrEmpty(expectedHex) || string.IsNullOrEmpty(actualHex) || expectedHex.Length != 64 || actualHex.Length != 64)
                return false;
            int diff = expectedHex.Length ^ actualHex.Length;
            for (int i = 0; i < expectedHex.Length && i < actualHex.Length; i++)
                diff |= expectedHex[i] ^ actualHex[i];
            return diff == 0;
        }

        public static bool VerifyBytesSha256FromManifestText(byte[] content, string manifestText, string expectedFileName)
        {
            if (content == null || string.IsNullOrEmpty(manifestText)) return false;
            string expectedHex = ExtractExpectedSha256(manifestText, expectedFileName);
            if (string.IsNullOrEmpty(expectedHex)) return false;

            byte[] actualBytes;
            using (var sha = SHA256.Create())
            {
                actualBytes = sha.ComputeHash(content);
            }
            var sb = new StringBuilder(64);
            foreach (byte b in actualBytes)
                sb.Append(b.ToString("x2"));
            return ConstantTimeHexEquals(expectedHex, sb.ToString());
        }

        public static bool VerifyFileSha256FromManifest(string filePath, string manifestPath, string expectedFileName)
        {
            if (string.IsNullOrEmpty(filePath) || string.IsNullOrEmpty(manifestPath) ||
                !File.Exists(filePath) || !File.Exists(manifestPath))
                return false;

            string expectedHex = ExtractExpectedSha256(File.ReadAllText(manifestPath), expectedFileName);
            if (string.IsNullOrEmpty(expectedHex))
                return false;

            byte[] actualBytes;
            using (var sha = SHA256.Create())
            using (var fs = File.OpenRead(filePath))
            {
                actualBytes = sha.ComputeHash(fs);
            }
            var sb = new StringBuilder(64);
            foreach (byte b in actualBytes)
                sb.Append(b.ToString("x2"));
            return ConstantTimeHexEquals(expectedHex, sb.ToString());
        }

        public static void ExtractZipSafe(string zipPath, string targetDir)
        {
            const int MaxEntries = 5000;
            const long MaxUncompressedBytes = 512L * 1024L * 1024L;

            string canonicalRoot = Path.GetFullPath(targetDir);
            if (!canonicalRoot.EndsWith(Path.DirectorySeparatorChar.ToString()))
                canonicalRoot += Path.DirectorySeparatorChar;
            Directory.CreateDirectory(canonicalRoot);

            using (ZipArchive archive = ZipFile.OpenRead(zipPath))
            {
                if (archive.Entries.Count > MaxEntries)
                    throw new InvalidOperationException("Gói zip vượt quá số lượng tệp cho phép.");

                long totalBytes = 0;
                foreach (ZipArchiveEntry entry in archive.Entries)
                {
                    if (string.IsNullOrEmpty(entry.FullName)) continue;
                    string rel = entry.FullName.Replace('/', Path.DirectorySeparatorChar);
                    if (Path.IsPathRooted(rel))
                        throw new InvalidOperationException("Phát hiện đường dẫn tuyệt đối không hợp lệ trong zip: " + entry.FullName);

                    string fullDest = Path.GetFullPath(Path.Combine(canonicalRoot, rel));
                    if (!fullDest.StartsWith(canonicalRoot, StringComparison.OrdinalIgnoreCase))
                        throw new InvalidOperationException("Phát hiện Zip Slip traversal: " + entry.FullName);

                    if (entry.FullName.EndsWith("/") || entry.FullName.EndsWith("\\"))
                    {
                        Directory.CreateDirectory(fullDest);
                        continue;
                    }

                    totalBytes += entry.Length;
                    if (totalBytes > MaxUncompressedBytes)
                        throw new InvalidOperationException("Tổng dung lượng giải nén vượt quá giới hạn 512 MiB.");

                    string parent = Path.GetDirectoryName(fullDest);
                    if (!string.IsNullOrEmpty(parent))
                        Directory.CreateDirectory(parent);

                    entry.ExtractToFile(fullDest, true);
                }
            }
        }

        private static string FindLocalManifest(string dir, string pkgName)
        {
            string perFile = Path.Combine(dir, pkgName + ".sha256");
            if (File.Exists(perFile)) return perFile;
            string sums = Path.Combine(dir, "SHA256SUMS.txt");
            if (File.Exists(sums)) return sums;
            return null;
        }

        public static string ExtractManifestVersion(string json)
        {
            if (string.IsNullOrWhiteSpace(json))
                return null;
            var match = Regex.Match(json, "\"version\"\\s*:\\s*\"([vV]?[0-9]+\\.[0-9]+\\.[0-9]+(?:-[0-9A-Za-z.-]+)?)\"");
            if (!match.Success)
                return null;
            string raw = match.Groups[1].Value.Trim();
            if (raw.StartsWith("v", StringComparison.OrdinalIgnoreCase))
                raw = raw.Substring(1);
            return raw.Length > 0 ? raw : null;
        }

        private static bool AcquirePackage(string pkgName, string destPath, string sourceDir, string manifestPubKey, string serverOrigin, out string failureDetail, out string resolvedVersion)
        {
            failureDetail = null;
            resolvedVersion = DefaultAppVersion;
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            string pubKey = manifestPubKey == null ? "" : manifestPubKey.Trim();
            bool requireSig = pubKey.Length > 0;
            string verifierExe = Path.Combine(baseDir, "release-signer.exe");
            if (!File.Exists(verifierExe) && !string.IsNullOrWhiteSpace(sourceDir))
            {
                string candidateTool = Path.Combine(sourceDir, "release-signer.exe");
                if (File.Exists(candidateTool)) verifierExe = candidateTool;
            }

            string[] localDirs = string.IsNullOrWhiteSpace(sourceDir)
                ? new[] { baseDir, Path.Combine(baseDir, "src"), DefaultLanShare }
                : new[] { sourceDir, baseDir, Path.Combine(baseDir, "src"), DefaultLanShare };
            foreach (string dir in localDirs)
            {
                if (string.IsNullOrWhiteSpace(dir)) continue;
                string candidate = Path.Combine(dir, pkgName);
                if (File.Exists(candidate))
                {
                    string manifest = FindLocalManifest(dir, pkgName);
                    if (string.IsNullOrEmpty(manifest))
                    {
                        Log("Skipping local " + candidate + ": missing SHA256SUMS.txt / .sha256 manifest");
                        continue;
                    }
                    string latestPath = Path.Combine(dir, "latest.json");
                    if (File.Exists(latestPath))
                    {
                        try
                        {
                            string parsedVer = ExtractManifestVersion(File.ReadAllText(latestPath));
                            if (!string.IsNullOrEmpty(parsedVer))
                                resolvedVersion = parsedVer;
                        }
                        catch { }
                    }
                    if (requireSig)
                    {
                        if (!VerifyManifestEd25519WithTool(verifierExe, latestPath, pubKey))
                        {
                            failureDetail = "Xác minh chữ ký Ed25519 của latest.json thất bại tại " + dir;
                            Log("ERROR: " + failureDetail);
                            return false;
                        }
                    }
                    File.Copy(candidate, destPath, true);
                    if (VerifyFileSha256FromManifest(destPath, manifest, pkgName))
                        return true;
                    try { File.Delete(destPath); } catch { }
                    failureDetail = "Mã SHA-256 của gói nội bộ không khớp với " + manifest;
                    Log("ERROR: " + failureDetail);
                    return false;
                }
            }

            string manifestUrl = serverOrigin + "/api/v1/releases/latest";
            string manifestStage = destPath + ".sha256";
            string latestStage = destPath + ".latest.json";
            try
            {
                Log("Fetching LAN release manifest: " + manifestUrl);
                using (var wc = new WebClient())
                {
                    wc.Headers.Add("User-Agent", "BVDKKH-Workspace-AutoInstaller/1.0");
                    string json = wc.DownloadString(manifestUrl);
                    if (!VerifyLanManifestMetadata(json, requireSignature: requireSig))
                    {
                        failureDetail = "Manifest từ " + manifestUrl + " không hợp lệ hoặc thiếu chữ ký.";
                        Log("ERROR: " + failureDetail);
                        return false;
                    }
                    string parsedVer = ExtractManifestVersion(json);
                    if (!string.IsNullOrEmpty(parsedVer))
                        resolvedVersion = parsedVer;
                    if (requireSig)
                    {
                        File.WriteAllText(latestStage, json, new UTF8Encoding(false));
                        if (!VerifyManifestEd25519WithTool(verifierExe, latestStage, pubKey))
                        {
                            failureDetail = "Xác minh chữ ký Ed25519 của manifest từ " + manifestUrl + " thất bại.";
                            Log("ERROR: " + failureDetail);
                            return false;
                        }
                    }

                    var urlMatch = Regex.Match(json, "\"url\"\\s*:\\s*\"([^\"]*/" + Regex.Escape(pkgName) + ")\"");
                    var shaMatch = Regex.Match(json, "\"sha256\"\\s*:\\s*\"([0-9a-fA-F]{64})\"");
                    if (!urlMatch.Success || !shaMatch.Success)
                    {
                        failureDetail = "Không tìm thấy đường dẫn hoặc SHA-256 của " + pkgName + " trong latest.json.";
                        Log("ERROR: " + failureDetail);
                        return false;
                    }

                    string pkgUrl = urlMatch.Groups[1].Value;
                    if (pkgUrl.StartsWith("/", StringComparison.Ordinal))
                        pkgUrl = serverOrigin + pkgUrl;
                    if (!IsAllowedReleaseUrl(pkgUrl) || !IsSameOrigin(serverOrigin, pkgUrl))
                    {
                        failureDetail = "URL tải gói bị từ chối vì không cùng origin LAN tin cậy (" + serverOrigin + "): " + pkgUrl;
                        Log("ERROR: " + failureDetail);
                        return false;
                    }

                    Log("Downloading package: " + pkgUrl);
                    File.WriteAllText(manifestStage, shaMatch.Groups[1].Value + "  " + pkgName + "\n", new UTF8Encoding(false));
                    wc.DownloadFile(pkgUrl, destPath);
                    bool ok = File.Exists(destPath) && VerifyFileSha256FromManifest(destPath, manifestStage, pkgName);
                    if (!ok)
                    {
                        try { File.Delete(destPath); } catch { }
                        failureDetail = "Mã SHA-256 của gói tải về từ " + pkgUrl + " không khớp với manifest.";
                        Log("ERROR: " + failureDetail);
                    }
                    return ok;
                }
            }
            catch (WebException wex)
            {
                try { File.Delete(destPath); } catch { }
                Log("ERROR (WebException " + wex.Status + ") downloading from " + serverOrigin + ": " + wex);
                if (wex.Status == WebExceptionStatus.TrustFailure)
                {
                    failureDetail = "Chứng chỉ TLS nội bộ (Root CA) của " + serverOrigin +
                                    " chưa được tin cậy trên Windows. Hãy tải bản bộ cài mới nhất từ máy chủ LAN hoặc đặt tệp ca.crt + ca.crt.sha256 cùng thư mục.";
                }
                else
                {
                    failureDetail = "Không thể kết nối hoặc tải gói từ " + serverOrigin + ": " + wex.Message;
                }
                return false;
            }
            catch (Exception ex)
            {
                try { File.Delete(destPath); } catch { }
                Log("ERROR downloading from " + serverOrigin + ": " + ex);
                failureDetail = ex.Message;
                return false;
            }
            finally
            {
                try { File.Delete(manifestStage); } catch { }
                try { File.Delete(latestStage); } catch { }
            }
        }

        private static bool StartAndVerifyServiceWithRollback(string mainHost, string rollbackDir, string targetDir)
        {
            if (InstalledServices.ServiceExists(InstalledServices.CurrentName))
                RunSc("config \"" + InstalledServices.CurrentName + "\" binPath= \"\\\"" + mainHost + "\\\" --service\" start= auto");
            else
                RunSc("create \"" + InstalledServices.CurrentName + "\" binPath= \"\\\"" + mainHost + "\\\" --service\" start= auto");
            RunSc("start \"" + InstalledServices.CurrentName + "\"");

            for (int i = 0; i < 45; i++)
            {
                if (InstalledServices.IsServiceRunning(InstalledServices.CurrentName))
                    return true;
                Thread.Sleep(1000);
            }

            RestoreDirectoryFiles(rollbackDir, targetDir);
            return false;
        }

        public static bool VerifyBundledRootCa(string certPath, string manifestPath)
        {
            if (string.IsNullOrEmpty(certPath) || string.IsNullOrEmpty(manifestPath))
                return false;
            return VerifyFileSha256FromManifest(certPath, manifestPath, Path.GetFileName(certPath));
        }

        public static int SyncExistingUserPinnedCaFiles(string usersRootDir, byte[] certBytes)
        {
            if (string.IsNullOrWhiteSpace(usersRootDir) || certBytes == null || certBytes.Length == 0 || !Directory.Exists(usersRootDir))
                return 0;

            int synced = 0;
            string[] userDirs;
            try
            {
                userDirs = Directory.GetDirectories(usersRootDir);
            }
            catch
            {
                return 0;
            }

            foreach (string userDir in userDirs)
            {
                try
                {
                    string userCaPath = Path.Combine(
                        userDir,
                        @"AppData\Roaming\BVDKKH\BVDKKH Workspace\app_data\certs\ca.crt");
                    if (File.Exists(userCaPath))
                    {
                        File.WriteAllBytes(userCaPath, certBytes);
                        synced++;
                    }
                }
                catch { }
            }

            return synced;
        }

        private static void InstallVerifiedRootCaBytes(byte[] certBytes, string dataDir)
        {
            var cert = new X509Certificate2(certBytes);
            try
            {
                bool isCa = false;
                foreach (X509Extension ext in cert.Extensions)
                {
                    var bc = ext as X509BasicConstraintsExtension;
                    if (bc != null && bc.CertificateAuthority)
                    {
                        isCa = true;
                        break;
                    }
                }
                if (!isCa)
                    throw new InvalidOperationException("Chứng chỉ Root CA không có BasicConstraints CA:TRUE.");

                using (var store = new X509Store(StoreName.Root, StoreLocation.LocalMachine))
                {
                    store.Open(OpenFlags.ReadWrite);
                    var existing = store.Certificates.Find(X509FindType.FindByThumbprint, cert.Thumbprint, false);
                    if (existing.Count == 0)
                        store.Add(cert);
                    store.Close();
                }

                if (!string.IsNullOrWhiteSpace(dataDir))
                {
                    Directory.CreateDirectory(dataDir);
                    File.WriteAllBytes(Path.Combine(dataDir, "ca.crt"), certBytes);
                }

                int synced = SyncExistingUserPinnedCaFiles(@"C:\Users", certBytes);
                if (synced > 0)
                    Log("Synced verified Root CA to " + synced + " existing user profile(s).");

                Log("Installed/verified Internal Root CA: subject=\"" + cert.Subject + "\" thumbprint=" + cert.Thumbprint);
            }
            finally
            {
                cert.Dispose();
            }
        }

        private static void InstallBundledRootCaIfVerified(string baseDir, string sourceDir, string dataDir)
        {
            string[] dirs = string.IsNullOrWhiteSpace(sourceDir)
                ? new[] { baseDir, Path.Combine(baseDir, "src") }
                : new[] { sourceDir, baseDir, Path.Combine(baseDir, "src") };
            string[] certNames = { "bvdkkh-root-ca.crt", "ca.crt" };

            foreach (string dir in dirs)
            {
                if (string.IsNullOrWhiteSpace(dir)) continue;
                foreach (string certName in certNames)
                {
                    string certPath = Path.Combine(dir, certName);
                    if (!File.Exists(certPath)) continue;

                    string manifest = FindLocalManifest(dir, certName);
                    if (string.IsNullOrEmpty(manifest) || !VerifyBundledRootCa(certPath, manifest))
                        throw new InvalidOperationException("Không xác minh được SHA-256 của chứng chỉ Root CA nội bộ (" + certName + ").");

                    InstallVerifiedRootCaBytes(File.ReadAllBytes(certPath), dataDir);
                    return;
                }
            }

            var asm = System.Reflection.Assembly.GetExecutingAssembly();
            using (Stream certStream = asm.GetManifestResourceStream("bvdkkh-root-ca.crt"))
            using (Stream shaStream = asm.GetManifestResourceStream("bvdkkh-root-ca.crt.sha256"))
            {
                if (certStream == null || shaStream == null) return;
                byte[] certBytes;
                using (var ms = new MemoryStream())
                {
                    certStream.CopyTo(ms);
                    certBytes = ms.ToArray();
                }
                string shaText;
                using (var sr = new StreamReader(shaStream, Encoding.UTF8))
                {
                    shaText = sr.ReadToEnd();
                }
                if (!VerifyBytesSha256FromManifestText(certBytes, shaText, "bvdkkh-root-ca.crt"))
                    throw new InvalidOperationException("Không xác minh được SHA-256 của chứng chỉ Root CA nội bộ nhúng trong bộ cài.");

                InstallVerifiedRootCaBytes(certBytes, dataDir);
            }
        }

        public static void WriteWorkspaceConfig(string dataDir, string serverOrigin)
        {
            string validated = NormalizeAndValidateServerOrigin(serverOrigin);
            if (validated == null)
                throw new InvalidOperationException("Địa chỉ máy chủ LAN không hợp lệ: " + serverOrigin);

            Uri uri = new Uri(validated);
            string host = uri.Host;
            string wsBase = "wss://" + uri.Authority + "/ws/bvdkkh";

            Directory.CreateDirectory(dataDir);
            string cfgPath = Path.Combine(dataDir, "workspace_config.json");
            string json = "{\n" +
                "  \"product\": \"BVDKKH Workspace\",\n" +
                "  \"protocol_version\": \"v2-workspace\",\n" +
                "  \"internal_api\": \"" + validated + "\",\n" +
                "  \"relay_ws_url\": \"" + wsBase + "\",\n" +
                "  \"relay_host\": \"" + host + "\",\n" +
                "  \"tcp_signal_port\": 21126,\n" +
                "  \"tcp_relay_port\": 21127,\n" +
                "  \"ws_relay_port\": 21128\n" +
                "}\n";
            File.WriteAllText(cfgPath, json, new UTF8Encoding(false));

            string hostSettingsPath = Path.Combine(dataDir, "bvdkkh_settings.json");
            if (!File.Exists(hostSettingsPath))
            {
                string settingsJson = "{\n" +
                    "  \"api_internal\": \"" + validated + "\",\n" +
                    "  \"relay_host\": \"" + host + "\"\n" +
                    "}\n";
                File.WriteAllText(hostSettingsPath, settingsJson, new UTF8Encoding(false));
            }
            else
            {
                string existing = File.ReadAllText(hostSettingsPath, Encoding.UTF8);
                string updated = Regex.Replace(
                    existing,
                    "(\"api_internal\"\\s*:\\s*\")[^\"]*(\")",
                    "${1}" + validated + "${2}");
                updated = Regex.Replace(
                    updated,
                    "(\"relay_host\"\\s*:\\s*\")[^\"]*(\")",
                    "${1}" + host + "${2}");
                if (!string.Equals(existing, updated, StringComparison.Ordinal))
                    File.WriteAllText(hostSettingsPath, updated, new UTF8Encoding(false));
            }
        }

        private static void MigrateAndCleanLegacyDirectories(string targetDir)
        {
            string pf = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
            string[] legacyNames = {
                "BVDKKH-Remote", "BVĐKKH - Remote", "BVDKKH - Remote", "BVDKKH-Message",
                Encoding.UTF8.GetString(Convert.FromBase64String("UnVzdERlc2s="))
            };
            foreach (string name in legacyNames)
            {
                string dir = Path.Combine(pf, name);
                if (!Directory.Exists(dir) || dir.Equals(targetDir, StringComparison.OrdinalIgnoreCase)) continue;
                try { Directory.Delete(dir, true); } catch { }
            }
        }

        private static void KillRelatedProcesses()
        {
            string legacyName = Encoding.UTF8.GetString(Convert.FromBase64String("cnVzdGRlc2s="));
            string[] procNames = {
                "workspace-host", "BVDKKH-Workspace",
                "bvdkkh-host", "bvdkkh-client", "BVDKKH-Remote", "BVĐKKH - Remote", "BVDKKH-Message",
                legacyName
            };
            foreach (string pName in procNames)
            {
                try
                {
                    foreach (Process p in Process.GetProcessesByName(pName))
                    {
                        try { p.Kill(); p.WaitForExit(3000); } catch { }
                    }
                }
                catch { }
            }
        }

        private static void CleanAndCreateShortcuts(string mainGui)
        {
            string commonDesktop = Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory);
            CleanShortcutsInDir(commonDesktop);
            try
            {
                foreach (string userDir in Directory.GetDirectories(@"C:\Users"))
                {
                    try
                    {
                        CleanShortcutsInDir(Path.Combine(userDir, "Desktop"));
                        CleanShortcutsInDir(Path.Combine(userDir, @"OneDrive\Desktop"));
                    }
                    catch { }
                }
            }
            catch { }

            CreateLnk(Path.Combine(commonDesktop, "BVDKKH Workspace.lnk"), mainGui);
            SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero);
        }

        private static void CleanShortcutsInDir(string dir)
        {
            if (!Directory.Exists(dir)) return;
            string legacyPrefix = Encoding.UTF8.GetString(Convert.FromBase64String("UnVzdERlc2s="));
            foreach (string file in Directory.GetFiles(dir, "*.lnk"))
            {
                string name = Path.GetFileNameWithoutExtension(file);
                if (name.StartsWith("BVĐKKH", StringComparison.OrdinalIgnoreCase) ||
                    name.StartsWith("BVDKKH", StringComparison.OrdinalIgnoreCase) ||
                    name.StartsWith(legacyPrefix, StringComparison.OrdinalIgnoreCase))
                {
                    try { File.Delete(file); } catch { }
                }
            }
        }

        private static void CreateLnk(string lnkPath, string targetExe)
        {
            try
            {
                Type shellType = Type.GetTypeFromProgID("WScript.Shell");
                if (shellType == null) return;
                dynamic shell = Activator.CreateInstance(shellType);
                dynamic sc = shell.CreateShortcut(lnkPath);
                sc.TargetPath = targetExe;
                sc.WorkingDirectory = Path.GetDirectoryName(targetExe);
                sc.IconLocation = targetExe + ",0";
                sc.Save();
            }
            catch { }
        }

        public static string ResolveDisplayIcon(string targetDir, string mainGui)
        {
            string bundledIco = Path.Combine(targetDir, "assets", "icon.ico");
            if (File.Exists(bundledIco))
                return bundledIco;
            return mainGui + ",0";
        }

        public static int ComputeDirectorySizeKb(string dir)
        {
            if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir))
                return 0;
            long totalBytes = 0;
            var stack = new System.Collections.Generic.Stack<string>();
            stack.Push(dir);
            while (stack.Count > 0)
            {
                string current = stack.Pop();
                try
                {
                    foreach (string file in Directory.GetFiles(current))
                    {
                        try { totalBytes += new FileInfo(file).Length; } catch { }
                    }
                    foreach (string sub in Directory.GetDirectories(current))
                        stack.Push(sub);
                }
                catch { }
            }
            if (totalBytes <= 0) return 0;
            return (int)Math.Min(int.MaxValue, (totalBytes + 1023L) / 1024L);
        }

        private static void RegisterSystemInstallation(string targetDir, string mainHost, string mainGui, string displayVersion = DefaultAppVersion)
        {
            try
            {
                using (var hklm = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64))
                {
                    using (var runKey = hklm.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\Run", true))
                    {
                        if (runKey != null)
                        {
                            try { runKey.DeleteValue("BVĐKKH - Remote", false); } catch { }
                            try { runKey.DeleteValue("BVDKKH-Remote", false); } catch { }
                            try { runKey.DeleteValue("BVDKKH-Message", false); } catch { }
                            runKey.SetValue("BVDKKH-Workspace", "\"" + mainGui + "\" --minimized");
                        }
                    }

                    foreach (string legacyKey in new[] {
                        @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\BVĐKKH - Remote",
                        @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\BVDKKH - Remote",
                        @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\BVDKKH-Remote",
                        @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\BVDKKH-Message"
                    })
                    {
                        try { hklm.DeleteSubKeyTree(legacyKey, false); } catch { }
                    }

                    using (var uninstKey = hklm.CreateSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\BVDKKH-Workspace"))
                    {
                        if (uninstKey != null)
                        {
                            uninstKey.SetValue("DisplayName", "BVDKKH Workspace", RegistryValueKind.String);
                            string versionValue = string.IsNullOrWhiteSpace(displayVersion) ? DefaultAppVersion : displayVersion;
                            uninstKey.SetValue("DisplayVersion", versionValue, RegistryValueKind.String);
                            uninstKey.SetValue("Publisher", "Bệnh viện Đa khoa Khánh Hòa", RegistryValueKind.String);
                            uninstKey.SetValue("DisplayIcon", ResolveDisplayIcon(targetDir, mainGui), RegistryValueKind.String);
                            uninstKey.SetValue("InstallLocation", targetDir, RegistryValueKind.String);
                            uninstKey.SetValue("UninstallString", "\"" + mainHost + "\" --uninstall", RegistryValueKind.String);
                            int sizeKb = ComputeDirectorySizeKb(targetDir);
                            if (sizeKb > 0)
                                uninstKey.SetValue("EstimatedSize", sizeKb, RegistryValueKind.DWord);
                            uninstKey.SetValue("NoModify", 1, RegistryValueKind.DWord);
                            uninstKey.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                            uninstKey.SetValue("WindowsInstaller", 0, RegistryValueKind.DWord);
                        }
                    }
                }
                SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero);
            }
            catch { }
        }

        /// <summary>
        /// Configures Windows Firewall in-process via COM API (HNetCfg.FwPolicy2)
        /// limited to Domain|Private profiles (0x3) and RFC1918 LAN addresses.
        /// Never spawns powershell.exe or netsh.exe.
        /// </summary>
        private static void ConfigureComFirewallRules(string mainHost, string mainGui)
        {
            try
            {
                Type policyType = Type.GetTypeFromProgID("HNetCfg.FwPolicy2");
                Type ruleType = Type.GetTypeFromProgID("HNetCfg.FWRule");
                if (policyType == null || ruleType == null) return;

                dynamic policy = Activator.CreateInstance(policyType);
                dynamic rules = policy.Rules;

                UpsertFirewallAppRule(rules, ruleType, "BVDKKH-Workspace Host", mainHost);
                if (!mainGui.Equals(mainHost, StringComparison.OrdinalIgnoreCase))
                    UpsertFirewallAppRule(rules, ruleType, "BVDKKH-Workspace Client", mainGui);

                UpsertFirewallPortRule(rules, ruleType, "BVDKKH-Workspace TCP Signal 21126", 6, "21126");
                UpsertFirewallPortRule(rules, ruleType, "BVDKKH-Workspace TCP Relay 21127", 6, "21127");
                UpsertFirewallPortRule(rules, ruleType, "BVDKKH-Workspace WS Relay 21128", 6, "21128");
                UpsertFirewallPortRule(rules, ruleType, "BVDKKH-Workspace WOL UDP 9", 17, "9");
                UpsertFirewallPortRule(rules, ruleType, "BVDKKH-Workspace WOL UDP 7", 17, "7");
            }
            catch { }
        }

        private static void UpsertFirewallAppRule(dynamic rules, Type ruleType, string name, string exePath)
        {
            try { rules.Remove(name); } catch { }
            dynamic rule = Activator.CreateInstance(ruleType);
            rule.Name = name;
            rule.ApplicationName = exePath;
            rule.Action = 1; // NET_FW_ACTION_ALLOW
            rule.Direction = 1; // NET_FW_RULE_DIR_IN
            rule.Enabled = true;
            rule.Profiles = 0x3; // Domain | Private
            rule.RemoteAddresses = "LocalSubnet,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16";
            rules.Add(rule);
        }

        private static void UpsertFirewallPortRule(dynamic rules, Type ruleType, string name, int protocol, string ports)
        {
            try { rules.Remove(name); } catch { }
            dynamic rule = Activator.CreateInstance(ruleType);
            rule.Name = name;
            rule.Protocol = protocol;
            rule.LocalPorts = ports;
            rule.Action = 1;
            rule.Direction = 1;
            rule.Enabled = true;
            rule.Profiles = 0x3; // Domain | Private
            rule.RemoteAddresses = "LocalSubnet,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16";
            rules.Add(rule);
        }

        public static bool SpawnDetachedWorker(string exePath, string workerArgs)
        {
            STARTUPINFO si = new STARTUPINFO();
            si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
            PROCESS_INFORMATION pi;
            var cmd = new StringBuilder("\"" + exePath + "\" " + workerArgs);
            if (CreateProcessW(null, cmd, IntPtr.Zero, IntPtr.Zero, false,
                DETACHED_PROCESS | CREATE_BREAKAWAY_FROM_JOB, IntPtr.Zero, null, ref si, out pi))
            {
                if (pi.hThread != IntPtr.Zero) CloseHandle(pi.hThread);
                if (pi.hProcess != IntPtr.Zero) CloseHandle(pi.hProcess);
                Log("SpawnDetachedWorker via CreateProcessW breakaway succeeded (pid=" + pi.dwProcessId + ")");
                return true;
            }
            int win32Err = Marshal.GetLastWin32Error();
            Log("CreateProcessW breakaway failed (win32=" + win32Err + "), falling back to Task Scheduler COM API...");
            return SpawnViaTaskSchedulerCom(exePath, workerArgs);
        }

        private static bool SpawnViaTaskSchedulerCom(string exePath, string workerArgs)
        {
            try
            {
                Type schedType = Type.GetTypeFromProgID("Schedule.Service");
                if (schedType == null)
                {
                    Log("ERROR: Schedule.Service COM ProgID not available");
                    return false;
                }
                dynamic service = Activator.CreateInstance(schedType);
                service.Connect();
                dynamic rootFolder = service.GetFolder("\\");
                dynamic taskDef = service.NewTask(0);

                taskDef.Principal.UserId = @"NT AUTHORITY\SYSTEM";
                taskDef.Principal.LogonType = 5; // TASK_LOGON_SERVICE_ACCOUNT
                taskDef.Principal.RunLevel = 1;  // TASK_RUNLEVEL_HIGHEST

                taskDef.Settings.Enabled = true;
                taskDef.Settings.AllowDemandStart = true;
                taskDef.Settings.StartWhenAvailable = true;
                taskDef.Settings.MultipleInstances = 0; // TASK_INSTANCES_PARALLEL
                taskDef.Settings.ExecutionTimeLimit = "PT15M";
                taskDef.Settings.DisallowStartIfOnBatteries = false;
                taskDef.Settings.StopIfGoingOnBatteries = false;

                dynamic action = taskDef.Actions.Create(0); // TASK_ACTION_EXEC
                action.Path = exePath;
                action.Arguments = workerArgs;

                dynamic registered = rootFolder.RegisterTaskDefinition(
                    UpgradeTaskName, taskDef, 6, "SYSTEM", null, 5, null);
                registered.Run(null);
                Log("SpawnViaTaskSchedulerCom succeeded for task " + UpgradeTaskName);
                return true;
            }
            catch (Exception ex)
            {
                Log("ERROR: SpawnViaTaskSchedulerCom failed: " + ex);
                return false;
            }
        }

        private static void DeleteUpgradeTaskBestEffort()
        {
            try
            {
                Type schedType = Type.GetTypeFromProgID("Schedule.Service");
                if (schedType == null) return;
                dynamic service = Activator.CreateInstance(schedType);
                service.Connect();
                dynamic rootFolder = service.GetFolder("\\");
                rootFolder.DeleteTask(UpgradeTaskName, 0);
            }
            catch { }
        }

        public static bool SpawnDetachedUpgrader(string exePath, string payloadDir)
        {
            return SpawnDetachedWorker(exePath, "--update \"" + payloadDir + "\" --from-job");
        }

        private static void RunSc(string args)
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
    }
}
