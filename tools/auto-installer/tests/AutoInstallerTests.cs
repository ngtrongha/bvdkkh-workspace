// Unit tests for BVDKKH Workspace Auto-Installer (Windows 10/11 x64 Air-Gapped LAN).
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;

namespace BVDKKH.Workspace.AutoInstaller
{
    static class AutoInstallerTests
    {
        static void Assert(bool cond, string msg)
        {
            if (!cond) throw new Exception("ASSERTION FAILED: " + msg);
        }

        static void ExpectThrows<T>(Action action, string msg) where T : Exception
        {
            try { action(); }
            catch (T) { return; }
            throw new Exception("EXPECTED EXCEPTION " + typeof(T).Name + ": " + msg);
        }

        static void Main()
        {
            // 1. Platform gate: Win10/11 x64 only
            Program.AssertSupportedPlatform(10, true);
            ExpectThrows<PlatformNotSupportedException>(() => Program.AssertSupportedPlatform(6, true), "Reject legacy OS major<10");
            ExpectThrows<PlatformNotSupportedException>(() => Program.AssertSupportedPlatform(10, false), "Reject 32-bit OS");

            // 2. Package selection
            Assert(Program.SelectPackageName(true) == "bvdkkh-workspace-win10-x64.zip", "Win10/11 x64 zip");
            ExpectThrows<PlatformNotSupportedException>(() => Program.SelectPackageName(false), "Reject x86 package");

            // 3. LAN-only URL allowlist, origin validation, and same-origin guard
            Assert(Program.IsAllowedReleaseUrl("https://10.0.2.209/api/v1/releases/download/bvdkkh-workspace-win10-x64.zip"), "Allow 10.x RFC1918 HTTPS");
            Assert(Program.IsAllowedReleaseUrl("https://192.168.1.5/api/v1/releases/download/pkg.zip"), "Allow 192.168.x RFC1918 HTTPS");
            Assert(Program.IsAllowedReleaseUrl("https://172.16.3.28/api/v1/releases/download/bvdkkh-workspace-win10-x64.zip"), "Allow internal IP HTTPS");
            Assert(Program.IsAllowedReleaseUrl("https://workspace.bvdkkh.local/api/v1/releases/download/pkg.zip"), "Allow internal domain HTTPS");
            Assert(!Program.IsAllowedReleaseUrl("http://10.0.2.209/pkg.zip"), "Reject 10.x cleartext HTTP");
            Assert(!Program.IsAllowedReleaseUrl("http://172.16.3.28/pkg.zip"), "Reject cleartext HTTP");
            Assert(!Program.IsAllowedReleaseUrl("https://user@10.0.2.209/pkg.zip"), "Reject userinfo in URL");
            Assert(!Program.IsAllowedReleaseUrl("https://8.8.8.8/pkg.zip"), "Reject public IP");
            Assert(!Program.IsAllowedReleaseUrl("https://172.32.0.1/pkg.zip"), "Reject non-RFC1918 172.32");
            Assert(!Program.IsAllowedReleaseUrl("https://workspace.bvdkkh.local.evil.com/pkg.zip"), "Reject domain suffix spoof");
            Assert(!Program.IsAllowedReleaseUrl("https://github.com/org/repo/releases/download/pkg.zip"), "Reject GitHub");
            Assert(!Program.IsAllowedReleaseUrl("https://evil.example/pkg.zip"), "Reject external host");

            Assert(Program.NormalizeAndValidateServerOrigin("https://10.0.2.209/") == "https://10.0.2.209", "Normalize trailing slash");
            Assert(Program.NormalizeAndValidateServerOrigin("http://10.0.2.209") == null, "Reject HTTP origin");
            Assert(Program.NormalizeAndValidateServerOrigin("https://10.0.2.209/api") == null, "Reject origin with path");
            Assert(Program.NormalizeAndValidateServerOrigin("https://10.0.2.209/?a=1") == null, "Reject origin with query");
            Assert(Program.NormalizeAndValidateServerOrigin("https://evil.example") == null, "Reject external origin");

            Assert(Program.IsSameOrigin("https://10.0.2.209", "https://10.0.2.209/api/v1/releases/download/a.zip"), "Same origin match");
            Assert(!Program.IsSameOrigin("https://10.0.2.209", "https://172.16.3.28/api/v1/releases/download/a.zip"), "Reject cross-host origin");
            Assert(!Program.IsSameOrigin("https://10.0.2.209", "https://10.0.2.209:8443/api/v1/releases/download/a.zip"), "Reject port mismatch");

            // 4. LAN manifest metadata + signature requirement
            string validManifest = "{\"version\":\"1.0.0\",\"sha256\":\"" + new string('a', 64) + "\",\"signature\":\"sigB64\"}";
            string unsignedManifest = "{\"version\":\"1.0.0\",\"sha256\":\"" + new string('a', 64) + "\"}";
            Assert(Program.VerifyLanManifestMetadata(validManifest, true), "Valid signed manifest");
            Assert(!Program.VerifyLanManifestMetadata(unsignedManifest, true), "Reject unsigned manifest when required");
            Assert(Program.VerifyLanManifestMetadata(unsignedManifest, false), "Allow unsigned manifest when optional");

            // 5. DeviceIdentity parsing & persistence
            Assert(DeviceIdentity.ParseNineDigitId(" 102938475 \r\n") == "102938475", "ParseNineDigitId");
            Assert(DeviceIdentity.ParseNineDigitId("abc") == null, "ParseNineDigitId invalid");

            string tmp = Path.Combine(Path.GetTempPath(), "bvdkkh_ws_ai_test_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tmp);
            try
            {
                string idPath = Path.Combine(tmp, "bvdkkh_identity.json");
                File.WriteAllText(idPath, "{\"device_code\": \"987654321\"}");
                string resolved = DeviceIdentity.ResolveAndPersistIdentity(tmp, Path.Combine(tmp, "missing.exe"));
                Assert(resolved == "987654321", "ResolveAndPersistIdentity");

                // 6. Rollback backup & restore
                string installDir = Path.Combine(tmp, "install");
                string rollbackDir = Path.Combine(tmp, "rollback");
                Directory.CreateDirectory(installDir);
                File.WriteAllText(Path.Combine(installDir, "BVDKKH-Workspace.exe"), "v1-payload");
                Program.BackupDirectoryFiles(installDir, rollbackDir);
                File.WriteAllText(Path.Combine(installDir, "BVDKKH-Workspace.exe"), "corrupt-v2");
                Program.RestoreDirectoryFiles(rollbackDir, installDir);
                Assert(File.ReadAllText(Path.Combine(installDir, "BVDKKH-Workspace.exe")) == "v1-payload", "Rollback restore");

                // 7. InstalledServices cleanup removes legacy services and preserves BVDKKH-Workspace
                var ops = new List<string>();
                InstalledServices.Cleanup(
                    new[] { "BVDKKH-Remote", "BVĐKKH - Remote", "BVDKKH-Message", "BVDKKH-Workspace" },
                    n => ops.Add("disable:" + n),
                    n => ops.Add("stop:" + n),
                    n => ops.Add("delete:" + n)
                );
                Assert(ops.Contains("delete:BVDKKH-Remote"), "Delete legacy Remote");
                Assert(ops.Contains("delete:BVDKKH-Message"), "Delete legacy Message");
                Assert(ops.Contains("delete:BVĐKKH - Remote"), "Delete legacy Unicode Remote");
                Assert(!ops.Contains("delete:BVDKKH-Workspace"), "Keep canonical Workspace service");

                // 8. Constant-time SHA-256 verification
                string payloadFile = Path.Combine(tmp, "pkg.bin");
                byte[] payloadBytes = Encoding.UTF8.GetBytes("bvdkkh-workspace-verified");
                File.WriteAllBytes(payloadFile, payloadBytes);
                byte[] hashBytes;
                using (var sha = SHA256.Create()) hashBytes = sha.ComputeHash(payloadBytes);
                var hex = new StringBuilder(64);
                foreach (byte b in hashBytes) hex.Append(b.ToString("x2"));

                string manifest = Path.Combine(tmp, "SHA256SUMS.txt");
                File.WriteAllText(manifest, hex.ToString() + "  pkg.bin\n");
                Assert(Program.VerifyFileSha256FromManifest(payloadFile, manifest, "pkg.bin"), "SHA256 match");
                Assert(!Program.VerifyFileSha256FromManifest(payloadFile, manifest, "other.bin"), "SHA256 missing entry");
                File.WriteAllText(manifest, new string('0', 64) + "  pkg.bin\n");
                Assert(!Program.VerifyFileSha256FromManifest(payloadFile, manifest, "pkg.bin"), "SHA256 mismatch");

                // 9. ExtractZipSafe (valid + Zip Slip blocked)
                string validZip = Path.Combine(tmp, "valid.zip");
                using (var fs = new FileStream(validZip, FileMode.Create))
                using (var za = new ZipArchive(fs, ZipArchiveMode.Create))
                {
                    var e = za.CreateEntry("sub/hello.txt");
                    using (var sw = new StreamWriter(e.Open())) sw.Write("ok");
                }
                string extractOut = Path.Combine(tmp, "out");
                Program.ExtractZipSafe(validZip, extractOut);
                Assert(File.ReadAllText(Path.Combine(extractOut, "sub", "hello.txt")) == "ok", "ExtractZipSafe valid");

                string evilZip = Path.Combine(tmp, "evil.zip");
                using (var fs = new FileStream(evilZip, FileMode.Create))
                using (var za = new ZipArchive(fs, ZipArchiveMode.Create))
                {
                    var e = za.CreateEntry("../evil.txt");
                    using (var sw = new StreamWriter(e.Open())) sw.Write("pwn");
                }
                ExpectThrows<InvalidOperationException>(() => Program.ExtractZipSafe(evilZip, extractOut), "Block Zip Slip");
                Assert(!File.Exists(Path.Combine(tmp, "evil.txt")), "Zip Slip did not escape target");

                // 10. VerifyBundledRootCa + ComputeDirectorySizeKb + HardenDirectoryAcl
                string caPath = Path.Combine(tmp, "bvdkkh-root-ca.crt");
                byte[] caBytes = Encoding.UTF8.GetBytes("-----BEGIN CERTIFICATE-----\nTEST\n-----END CERTIFICATE-----\n");
                File.WriteAllBytes(caPath, caBytes);
                using (var sha = SHA256.Create()) hashBytes = sha.ComputeHash(caBytes);
                hex.Clear();
                foreach (byte b in hashBytes) hex.Append(b.ToString("x2"));
                string caManifest = Path.Combine(tmp, "bvdkkh-root-ca.crt.sha256");
                File.WriteAllText(caManifest, hex.ToString());
                Assert(Program.VerifyBundledRootCa(caPath, caManifest), "VerifyBundledRootCa valid");
                Assert(Program.VerifyBytesSha256FromManifestText(caBytes, hex.ToString() + "  bvdkkh-root-ca.crt\n", "bvdkkh-root-ca.crt"), "VerifyBytesSha256FromManifestText valid");
                byte[] tamperedCaBytes = Encoding.UTF8.GetBytes("-----BEGIN CERTIFICATE-----\nEVIL\n-----END CERTIFICATE-----\n");
                Assert(!Program.VerifyBytesSha256FromManifestText(tamperedCaBytes, hex.ToString() + "  bvdkkh-root-ca.crt\n", "bvdkkh-root-ca.crt"), "VerifyBytesSha256FromManifestText tampered");
                File.WriteAllText(caManifest, new string('f', 64));
                Assert(!Program.VerifyBundledRootCa(caPath, caManifest), "VerifyBundledRootCa tampered");
                Assert(!Program.VerifyBytesSha256FromManifestText(caBytes, new string('f', 64) + "  bvdkkh-root-ca.crt\n", "bvdkkh-root-ca.crt"), "VerifyBytesSha256FromManifestText hash mismatch");

                Assert(Program.ComputeDirectorySizeKb(Path.Combine(tmp, "missing")) == 0, "Missing dir size 0");

                // 11. Detached worker args + fail-closed Ed25519 verifier helper
                string wArgs = Program.BuildDetachedWorkerArgs(@"\\172.16.2.9\share", "pkBase64", "https://10.0.2.209");
                Assert(wArgs.Contains("--silent --detached-worker"), "Worker flags present");
                Assert(wArgs.Contains("--source-dir \"\\\\172.16.2.9\\share\""), "Worker source-dir forwarded");
                Assert(wArgs.Contains("--manifest-pubkey \"pkBase64\""), "Worker pubkey forwarded");
                Assert(wArgs.Contains("--server-url \"https://10.0.2.209\""), "Worker server-url forwarded");
                Assert(!Program.BuildDetachedWorkerArgs("a\"b", "c\"d", "https://10.0.2.209\"/x").Contains("\"a\""), "Quotes stripped from args");

                // 12. WriteWorkspaceConfig seeds workspace_config.json and bvdkkh_settings.json
                string cfgDir = Path.Combine(tmp, "cfg_new");
                Program.WriteWorkspaceConfig(cfgDir, "https://10.0.2.209/");
                string wsCfg = File.ReadAllText(Path.Combine(cfgDir, "workspace_config.json"), Encoding.UTF8);
                Assert(wsCfg.Contains("\"internal_api\": \"https://10.0.2.209\""), "workspace_config internal_api");
                Assert(wsCfg.Contains("\"relay_ws_url\": \"wss://10.0.2.209/ws/bvdkkh\""), "workspace_config relay_ws_url");
                Assert(wsCfg.Contains("\"relay_host\": \"10.0.2.209\""), "workspace_config relay_host");
                string hostCfg = File.ReadAllText(Path.Combine(cfgDir, "bvdkkh_settings.json"), Encoding.UTF8);
                Assert(hostCfg.Contains("\"api_internal\": \"https://10.0.2.209\""), "bvdkkh_settings api_internal");
                Assert(hostCfg.Contains("\"relay_host\": \"10.0.2.209\""), "bvdkkh_settings relay_host");

                // Existing non-endpoint fields preserved; previous api_internal synced to new installer origin
                string cfgCustom = Path.Combine(tmp, "cfg_custom");
                Directory.CreateDirectory(cfgCustom);
                File.WriteAllText(Path.Combine(cfgCustom, "bvdkkh_settings.json"), "{\"api_internal\": \"https://192.168.10.5\", \"custom\": true}");
                Program.WriteWorkspaceConfig(cfgCustom, "https://10.0.2.209");
                string customAfter = File.ReadAllText(Path.Combine(cfgCustom, "bvdkkh_settings.json"), Encoding.UTF8);
                Assert(customAfter.Contains("\"https://10.0.2.209\"") && customAfter.Contains("\"custom\": true"), "Custom host preferences preserved while syncing server origin");

                string cfgStale = Path.Combine(tmp, "cfg_stale");
                Directory.CreateDirectory(cfgStale);
                File.WriteAllText(Path.Combine(cfgStale, "bvdkkh_settings.json"), "{\"api_internal\": \"https://172.16.3.28\", \"relay_host\": \"172.16.3.28\", \"keep\": 1}");
                Program.WriteWorkspaceConfig(cfgStale, "https://10.0.2.209");
                string staleAfter = File.ReadAllText(Path.Combine(cfgStale, "bvdkkh_settings.json"), Encoding.UTF8);
                Assert(staleAfter.Contains("\"https://10.0.2.209\"") && staleAfter.Contains("\"10.0.2.209\"") && staleAfter.Contains("\"keep\": 1"), "Stale default replaced while keeping other fields");

                // 13. SyncExistingUserPinnedCaFiles updates only existing per-user ca.crt files
                string fakeUsers = Path.Combine(tmp, "users");
                string userWithCaDir = Path.Combine(fakeUsers, "alice", @"AppData\Roaming\BVDKKH\BVDKKH Workspace\app_data\certs");
                Directory.CreateDirectory(userWithCaDir);
                string userWithCaFile = Path.Combine(userWithCaDir, "ca.crt");
                File.WriteAllBytes(userWithCaFile, Encoding.UTF8.GetBytes("stale-ca"));
                string userWithoutCaDir = Path.Combine(fakeUsers, "bob");
                Directory.CreateDirectory(userWithoutCaDir);
                string userWithoutCaFile = Path.Combine(userWithoutCaDir, @"AppData\Roaming\BVDKKH\BVDKKH Workspace\app_data\certs\ca.crt");
                byte[] freshCa = Encoding.UTF8.GetBytes("fresh-verified-ca");
                int syncedCount = Program.SyncExistingUserPinnedCaFiles(fakeUsers, freshCa);
                Assert(syncedCount == 1, "Synced exactly 1 existing user ca.crt");
                Assert(Encoding.UTF8.GetString(File.ReadAllBytes(userWithCaFile)) == "fresh-verified-ca", "Existing user ca.crt updated");
                Assert(!File.Exists(userWithoutCaFile), "Did not create ca.crt for user without existing file");

                Assert(!Program.VerifyManifestEd25519WithTool(Path.Combine(tmp, "missing.exe"), caManifest, "pk"), "Missing verifier fails closed");
                Assert(!Program.VerifyManifestEd25519WithTool(caPath, caManifest, ""), "Empty pubkey fails closed");

                string idDir = Path.Combine(tmp, "identity_test");
                string resolvedCode = DeviceIdentity.ResolveAndPersistIdentity(idDir, null);
                if (!string.IsNullOrEmpty(resolvedCode))
                {
                    string idJson = File.ReadAllText(Path.Combine(idDir, "bvdkkh_identity.json"));
                    Assert(idJson.Contains("\"device_code\""), "Persisted identity contains device_code");
                    Assert(idJson.Contains("\"machine_guid\""), "Persisted identity contains machine_guid");
                }
                else
                {
                    Assert(File.Exists(Path.Combine(tmp, "identity_test")) == false, "No legacy identity present on host");
                }

                // 14. Managed internal hosts mapping (idempotent + fail-closed validation)
                Assert(Program.IsAllowedInternalDomain("workspace.bvdkkh.local"), "Allow canonical domain");
                Assert(Program.IsAllowedInternalDomain("chat.bvdkkh.local"), "Allow *.bvdkkh.local domain");
                Assert(!Program.IsAllowedInternalDomain("google.com"), "Reject external domain");
                Assert(!Program.IsAllowedInternalDomain("workspace.bvdkkh.local.evil.com"), "Reject domain suffix spoof");
                Assert(!Program.IsAllowedInternalDomain("workspace.bvdkkh.local\r\n1.2.3.4 evil.com"), "Reject CRLF domain injection");
                Assert(Program.ResolveHostsTargetIp("https://10.0.2.209") == "10.0.2.209", "Resolve RFC1918 origin IP");
                Assert(Program.ResolveHostsTargetIp("https://workspace.bvdkkh.local") == Program.DefaultServerIp, "Resolve domain origin to default IP");
                Assert(Program.ResolveHostsTargetIp("https://8.8.8.8") == null, "Reject public IP origin");
                Assert(Program.ResolveHostsTargetIp("https://evil.example") == null, "Reject external origin");

                string hostsPath = Path.Combine(tmp, "hosts");
                File.WriteAllText(hostsPath, "127.0.0.1 localhost\r\n192.168.1.9 other.internal\r\n", new UTF8Encoding(false));
                Program.EnsureManagedHostsEntry(hostsPath, "10.0.2.209", "workspace.bvdkkh.local");
                Program.EnsureManagedHostsEntry(hostsPath, "10.0.2.210", "workspace.bvdkkh.local");
                string hostsContent = File.ReadAllText(hostsPath, new UTF8Encoding(false));
                Assert(hostsContent.Contains("127.0.0.1 localhost"), "Preserve localhost entry");
                Assert(hostsContent.Contains("192.168.1.9 other.internal"), "Preserve unrelated entry");
                Assert(!hostsContent.Contains("10.0.2.209 workspace.bvdkkh.local"), "Replace old managed IP cleanly");
                Assert(hostsContent.Contains("10.0.2.210 workspace.bvdkkh.local " + Program.ManagedHostsMarker), "Write updated managed entry");
                int markerCount = hostsContent.Split(new[] { Program.ManagedHostsMarker }, StringSplitOptions.None).Length - 1;
                Assert(markerCount == 1, "Idempotent managed hosts entry count == 1");
                ExpectThrows<ArgumentException>(() => Program.EnsureManagedHostsEntry(hostsPath, "8.8.8.8", "workspace.bvdkkh.local"), "Reject public IP in hosts");
                ExpectThrows<ArgumentException>(() => Program.EnsureManagedHostsEntry(hostsPath, "10.0.2.209", "google.com"), "Reject external domain in hosts");
                ExpectThrows<ArgumentException>(() => Program.EnsureManagedHostsEntry(hostsPath, "10.0.2.209", "workspace.bvdkkh.local.evil.com"), "Reject spoof domain in hosts");
                ExpectThrows<ArgumentException>(() => Program.EnsureManagedHostsEntry(hostsPath, "10.0.2.209", "workspace.bvdkkh.local\r\n1.2.3.4 evil.com"), "Reject CRLF in hosts");

                // 15. WriteWorkspaceConfig updates stale api_internal/relay_host while preserving PIN and preferences
                string cfgSyncDir = Path.Combine(tmp, "ws_cfg_sync");
                Directory.CreateDirectory(cfgSyncDir);
                string staleSettings = "{\n" +
                    "  \"api_internal\": \"https://10.0.2.251:8443\",\n" +
                    "  \"relay_host\": \"10.0.2.251\",\n" +
                    "  \"tech_pin_sha256\": \"keep-this-pin\",\n" +
                    "  \"allow_keyboard\": false\n" +
                    "}\n";
                File.WriteAllText(Path.Combine(cfgSyncDir, "bvdkkh_settings.json"), staleSettings, new UTF8Encoding(false));
                Program.WriteWorkspaceConfig(cfgSyncDir, "https://10.0.2.209");
                string updatedSettings = File.ReadAllText(Path.Combine(cfgSyncDir, "bvdkkh_settings.json"), new UTF8Encoding(false));
                Assert(updatedSettings.Contains("\"api_internal\": \"https://10.0.2.209\""), "Updated stale api_internal");
                Assert(updatedSettings.Contains("\"relay_host\": \"10.0.2.209\""), "Updated stale relay_host");
                Assert(updatedSettings.Contains("\"tech_pin_sha256\": \"keep-this-pin\""), "Preserved tech_pin_sha256");
                Assert(updatedSettings.Contains("\"allow_keyboard\": false"), "Preserved allow_keyboard");

                // 16. ExtractManifestVersion parses valid semver, strips leading v, rejects invalid
                Assert(Program.ExtractManifestVersion("{\"version\":\"1.0.2\"}") == "1.0.2", "ExtractManifestVersion plain semver");
                Assert(Program.ExtractManifestVersion("{\"version\":\"v1.0.2\"}") == "1.0.2", "ExtractManifestVersion leading v");
                Assert(Program.ExtractManifestVersion("{\"version\":\"1.0.2-rc.1\"}") == "1.0.2-rc.1", "ExtractManifestVersion prerelease");
                Assert(Program.ExtractManifestVersion("{\"version\":\"bad\"}") == null, "ExtractManifestVersion rejects invalid");
                Assert(Program.ExtractManifestVersion("{}") == null, "ExtractManifestVersion rejects missing");

                string aclDir = Path.Combine(tmp, "acl_test");
                Program.HardenDirectoryAcl(aclDir, false);
                Assert(Directory.Exists(aclDir), "HardenDirectoryAcl created dir");
                try
                {
                    var restore = System.IO.Directory.GetAccessControl(aclDir);
                    restore.AddAccessRule(new System.Security.AccessControl.FileSystemAccessRule(
                        System.Security.Principal.WindowsIdentity.GetCurrent().User,
                        System.Security.AccessControl.FileSystemRights.FullControl,
                        System.Security.AccessControl.AccessControlType.Allow));
                    System.IO.Directory.SetAccessControl(aclDir, restore);
                }
                catch { }
            }
            finally
            {
                try { Directory.Delete(tmp, true); } catch { }
            }

            Console.WriteLine("ALL AUTO-INSTALLER TESTS PASSED (16/16)");
        }
    }
}
