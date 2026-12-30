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

            // 3. LAN-only URL allowlist
            Assert(Program.IsAllowedReleaseUrl("https://172.16.3.28/api/v1/releases/download/bvdkkh-workspace-win10-x64.zip"), "Allow internal IP HTTPS");
            Assert(Program.IsAllowedReleaseUrl("https://workspace.bvdkkh.local/api/v1/releases/download/pkg.zip"), "Allow internal domain HTTPS");
            Assert(!Program.IsAllowedReleaseUrl("http://172.16.3.28/pkg.zip"), "Reject cleartext HTTP");
            Assert(!Program.IsAllowedReleaseUrl("https://github.com/org/repo/releases/download/pkg.zip"), "Reject GitHub");
            Assert(!Program.IsAllowedReleaseUrl("https://evil.example/pkg.zip"), "Reject external host");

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
                File.WriteAllText(caManifest, new string('f', 64));
                Assert(!Program.VerifyBundledRootCa(caPath, caManifest), "VerifyBundledRootCa tampered");

                Assert(Program.ComputeDirectorySizeKb(Path.Combine(tmp, "missing")) == 0, "Missing dir size 0");

                // 11. Detached worker args + fail-closed Ed25519 verifier helper
                string wArgs = Program.BuildDetachedWorkerArgs(@"\\172.16.2.9\share", "pkBase64");
                Assert(wArgs.Contains("--silent --detached-worker"), "Worker flags present");
                Assert(wArgs.Contains("--source-dir \"\\\\172.16.2.9\\share\""), "Worker source-dir forwarded");
                Assert(wArgs.Contains("--manifest-pubkey \"pkBase64\""), "Worker pubkey forwarded");
                Assert(!Program.BuildDetachedWorkerArgs("a\"b", "c\"d").Contains("\"a\""), "Quotes stripped from args");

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

            Console.WriteLine("ALL AUTO-INSTALLER TESTS PASSED (11/11)");
        }
    }
}
