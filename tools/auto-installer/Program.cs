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
        public const string LanManifestUrl = "https://172.16.3.28/api/v1/releases/latest";
        public const string CanonicalInstallSubdir = "BVDKKH-Workspace";
        public const string CanonicalDataDir = @"C:\ProgramData\BVDKKH-Workspace";
        public const string CanonicalHostExe = "workspace-host.exe";
        public const string CanonicalClientExe = "BVDKKH-Workspace.exe";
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
                string workerArgs = BuildDetachedWorkerArgs(sourceDir, manifestPubKey);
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
                    RunInstallation(msg => Log(msg), sourceDir, manifestPubKey);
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
                    RunInstallation(msg => Log(msg), sourceDir, manifestPubKey);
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
                form.Text = "BVDKKH Workspace Auto-Installer v1.0.0";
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
                            }, sourceDir, manifestPubKey);
                            if (!form.IsDisposed)
                                form.BeginInvoke((Action)(() => form.Close()));
                        }
                        catch (Exception ex)
                        {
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

        public static bool IsAllowedReleaseUrl(string url)
        {
            if (string.IsNullOrEmpty(url)) return false;
            return url.StartsWith("https://172.16.3.28/", StringComparison.OrdinalIgnoreCase) ||
                   url.StartsWith("https://workspace.bvdkkh.local/", StringComparison.OrdinalIgnoreCase);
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

        public static string BuildDetachedWorkerArgs(string sourceDir, string manifestPubKey)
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

        private static void RunInstallation(Action<string> report, string sourceDir, string manifestPubKey)
        {
            AssertSupportedPlatform(Environment.OSVersion.Version.Major, Environment.Is64BitOperatingSystem);
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;

            report("Đang kiểm tra định danh thiết bị & phân quyền dữ liệu...");
            HardenDirectoryAcl(CanonicalDataDir, true);
            string resolvedId = DeviceIdentity.ResolveAndPersistIdentity(CanonicalDataDir, DeviceIdentity.LegacyExePath);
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
            if (!AcquirePackage(pkgName, stagePath, sourceDir, manifestPubKey))
                throw new InvalidOperationException("Không thể tải hoặc xác minh SHA-256/chữ ký của gói " + pkgName);

            report("Đang giải nén an toàn vào " + targetDir + "...");
            ExtractZipSafe(stagePath, targetDir);
            try { File.Delete(stagePath); } catch { }

            string mainHost = Path.Combine(targetDir, CanonicalHostExe);
            string mainGui = File.Exists(Path.Combine(targetDir, CanonicalClientExe))
                ? Path.Combine(targetDir, CanonicalClientExe)
                : mainHost;

            InstallBundledRootCaIfVerified(baseDir);
            WriteWorkspaceConfig();
            ConfigureComFirewallRules(mainHost, mainGui);
            CleanAndCreateShortcuts(mainGui);
            RegisterSystemInstallation(targetDir, mainHost, mainGui);

            report("Đang khởi động dịch vụ BVDKKH-Workspace...");
            if (!StartAndVerifyServiceWithRollback(mainHost, rollbackDir, targetDir))
            {
                Log("ERROR: BVDKKH-Workspace service failed to reach Running within 45s; rolled back.");
                throw new InvalidOperationException("Dịch vụ mới không phản hồi sau 45 giây; đã tự động khôi phục bản cũ.");
            }

            report("Hoàn tất cài đặt BVDKKH Workspace v1.0.0.");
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

        public static bool VerifyFileSha256FromManifest(string filePath, string manifestPath, string expectedFileName)
        {
            if (string.IsNullOrEmpty(filePath) || string.IsNullOrEmpty(manifestPath) ||
                !File.Exists(filePath) || !File.Exists(manifestPath))
                return false;

            string expectedHex = null;
            string[] lines = File.ReadAllLines(manifestPath);
            foreach (string raw in lines)
            {
                string line = raw == null ? "" : raw.Trim();
                if (line.Length == 0 || line.StartsWith("#")) continue;

                Match singleMatch = Regex.Match(line, "^([0-9a-fA-F]{64})$");
                if (singleMatch.Success)
                {
                    expectedHex = singleMatch.Groups[1].Value.ToLowerInvariant();
                    break;
                }

                Match m = Regex.Match(line, "^([0-9a-fA-F]{64})\\s+[*]?(.+)$");
                if (m.Success)
                {
                    string entryName = Path.GetFileName(m.Groups[2].Value.Trim());
                    if (string.Equals(entryName, expectedFileName, StringComparison.OrdinalIgnoreCase))
                    {
                        expectedHex = m.Groups[1].Value.ToLowerInvariant();
                        break;
                    }
                }
            }

            if (string.IsNullOrEmpty(expectedHex) || expectedHex.Length != 64)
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
            string actualHex = sb.ToString();

            int diff = expectedHex.Length ^ actualHex.Length;
            for (int i = 0; i < expectedHex.Length && i < actualHex.Length; i++)
                diff |= expectedHex[i] ^ actualHex[i];
            return diff == 0;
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

        private static bool AcquirePackage(string pkgName, string destPath, string sourceDir, string manifestPubKey)
        {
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
                        continue;
                    if (requireSig)
                    {
                        string latestPath = Path.Combine(dir, "latest.json");
                        if (!VerifyManifestEd25519WithTool(verifierExe, latestPath, pubKey))
                            return false;
                    }
                    File.Copy(candidate, destPath, true);
                    if (VerifyFileSha256FromManifest(destPath, manifest, pkgName))
                        return true;
                    try { File.Delete(destPath); } catch { }
                    return false;
                }
            }

            string manifestStage = destPath + ".sha256";
            string latestStage = destPath + ".latest.json";
            try
            {
                using (var wc = new WebClient())
                {
                    wc.Headers.Add("User-Agent", "BVDKKH-Workspace-AutoInstaller/1.0");
                    string json = wc.DownloadString(LanManifestUrl);
                    if (!VerifyLanManifestMetadata(json, requireSignature: requireSig))
                        return false;
                    if (requireSig)
                    {
                        File.WriteAllText(latestStage, json, new UTF8Encoding(false));
                        if (!VerifyManifestEd25519WithTool(verifierExe, latestStage, pubKey))
                            return false;
                    }

                    var urlMatch = Regex.Match(json, "\"url\"\\s*:\\s*\"([^\"]*/" + Regex.Escape(pkgName) + ")\"");
                    var shaMatch = Regex.Match(json, "\"sha256\"\\s*:\\s*\"([0-9a-fA-F]{64})\"");
                    if (!urlMatch.Success || !shaMatch.Success) return false;

                    string pkgUrl = urlMatch.Groups[1].Value;
                    if (pkgUrl.StartsWith("/", StringComparison.Ordinal))
                        pkgUrl = "https://172.16.3.28" + pkgUrl;
                    if (!IsAllowedReleaseUrl(pkgUrl)) return false;

                    File.WriteAllText(manifestStage, shaMatch.Groups[1].Value + "  " + pkgName + "\n", new UTF8Encoding(false));
                    wc.DownloadFile(pkgUrl, destPath);
                    bool ok = File.Exists(destPath) && VerifyFileSha256FromManifest(destPath, manifestStage, pkgName);
                    if (!ok)
                    {
                        try { File.Delete(destPath); } catch { }
                    }
                    return ok;
                }
            }
            catch
            {
                try { File.Delete(destPath); } catch { }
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

        private static void InstallBundledRootCaIfVerified(string baseDir)
        {
            string[] dirs = { baseDir, Path.Combine(baseDir, "src") };
            foreach (string dir in dirs)
            {
                string certPath = Path.Combine(dir, "bvdkkh-root-ca.crt");
                if (!File.Exists(certPath)) continue;

                string manifest = FindLocalManifest(dir, "bvdkkh-root-ca.crt");
                if (string.IsNullOrEmpty(manifest) || !VerifyBundledRootCa(certPath, manifest))
                    throw new InvalidOperationException("Không xác minh được SHA-256 của chứng chỉ Root CA nội bộ.");

                var cert = new X509Certificate2(certPath);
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
                }
                finally
                {
                    cert.Dispose();
                }
                return;
            }
        }

        private static void WriteWorkspaceConfig()
        {
            Directory.CreateDirectory(CanonicalDataDir);
            string cfgPath = Path.Combine(CanonicalDataDir, "workspace_config.json");
            string json = "{\n" +
                "  \"product\": \"BVDKKH Workspace\",\n" +
                "  \"protocol_version\": \"v2-workspace\",\n" +
                "  \"internal_api\": \"https://172.16.3.28\",\n" +
                "  \"relay_ws_url\": \"wss://172.16.3.28/ws/bvdkkh\",\n" +
                "  \"relay_host\": \"172.16.3.28\",\n" +
                "  \"tcp_signal_port\": 21126,\n" +
                "  \"tcp_relay_port\": 21127,\n" +
                "  \"ws_relay_port\": 21128\n" +
                "}\n";
            File.WriteAllText(cfgPath, json, new UTF8Encoding(false));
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

        private static void RegisterSystemInstallation(string targetDir, string mainHost, string mainGui)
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
                            uninstKey.SetValue("DisplayVersion", "1.0.0", RegistryValueKind.String);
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
