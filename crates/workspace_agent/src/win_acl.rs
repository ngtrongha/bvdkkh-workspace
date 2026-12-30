//! Windows System32 path resolution, DPAPI local-machine secret protection,
//! and SDDL-based NTFS ACL hardening without external subprocesses.

use std::path::{Path, PathBuf};

/// Returns the absolute path to an executable inside Windows `System32`.
pub fn system32_exe(name: &str) -> PathBuf {
    #[cfg(windows)]
    {
        use windows::Win32::System::SystemInformation::GetSystemDirectoryW;
        let mut buf = [0u16; 260];
        let len = unsafe { GetSystemDirectoryW(Some(&mut buf)) } as usize;
        if len > 0 && len < buf.len() {
            let dir = String::from_utf16_lossy(&buf[..len]);
            return PathBuf::from(dir).join(name);
        }
        PathBuf::from(r"C:\Windows\System32").join(name)
    }
    #[cfg(not(windows))]
    {
        PathBuf::from(name)
    }
}

const DPAPI_PREFIX: &str = "dpapi:v1:";

/// Protects a secret string with Windows DPAPI (`CRYPTPROTECT_LOCAL_MACHINE`).
pub fn protect_secret_dpapi(plain: &str) -> Result<String, String> {
    if plain.is_empty() {
        return Ok(String::new());
    }
    if plain.starts_with(DPAPI_PREFIX) {
        return Ok(plain.to_string());
    }
    #[cfg(windows)]
    {
        use base64::Engine;
        use windows::Win32::Foundation::{HLOCAL, LocalFree};
        use windows::Win32::Security::Cryptography::{
            CRYPT_INTEGER_BLOB, CRYPTPROTECT_LOCAL_MACHINE, CRYPTPROTECT_UI_FORBIDDEN,
            CryptProtectData,
        };

        let mut input_bytes = plain.as_bytes().to_vec();
        let in_blob = CRYPT_INTEGER_BLOB {
            cbData: input_bytes.len() as u32,
            pbData: input_bytes.as_mut_ptr(),
        };
        let mut out_blob = CRYPT_INTEGER_BLOB::default();
        let ok = unsafe {
            CryptProtectData(
                &in_blob,
                None,
                None,
                None,
                None,
                CRYPTPROTECT_LOCAL_MACHINE | CRYPTPROTECT_UI_FORBIDDEN,
                &mut out_blob,
            )
        };
        if ok.is_err() {
            return Err(format!("CryptProtectData failed: {:?}", ok.err()));
        }
        let protected = unsafe {
            let slice = std::slice::from_raw_parts(out_blob.pbData, out_blob.cbData as usize);
            let encoded = base64::engine::general_purpose::STANDARD.encode(slice);
            let _ = LocalFree(HLOCAL(out_blob.pbData as *mut _));
            encoded
        };
        Ok(format!("{DPAPI_PREFIX}{protected}"))
    }
    #[cfg(not(windows))]
    {
        Ok(plain.to_string())
    }
}

/// Unprotects a `dpapi:v1:`-prefixed secret (or returns legacy plaintext unchanged).
pub fn unprotect_secret_dpapi(stored: &str) -> Result<String, String> {
    let Some(b64) = stored.strip_prefix(DPAPI_PREFIX) else {
        return Ok(stored.to_string());
    };
    #[cfg(windows)]
    {
        use base64::Engine;
        use windows::Win32::Foundation::{HLOCAL, LocalFree};
        use windows::Win32::Security::Cryptography::{
            CRYPT_INTEGER_BLOB, CRYPTPROTECT_UI_FORBIDDEN, CryptUnprotectData,
        };

        let mut cipher = base64::engine::general_purpose::STANDARD
            .decode(b64.trim())
            .map_err(|e| format!("invalid dpapi base64: {e}"))?;
        let in_blob = CRYPT_INTEGER_BLOB {
            cbData: cipher.len() as u32,
            pbData: cipher.as_mut_ptr(),
        };
        let mut out_blob = CRYPT_INTEGER_BLOB::default();
        let ok = unsafe {
            CryptUnprotectData(
                &in_blob,
                None,
                None,
                None,
                None,
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out_blob,
            )
        };
        if ok.is_err() {
            return Err(format!("CryptUnprotectData failed: {:?}", ok.err()));
        }
        let plain = unsafe {
            let slice = std::slice::from_raw_parts(out_blob.pbData, out_blob.cbData as usize);
            let s =
                String::from_utf8(slice.to_vec()).map_err(|e| format!("dpapi utf8 decode: {e}"));
            let _ = LocalFree(HLOCAL(out_blob.pbData as *mut _));
            s?
        };
        Ok(plain)
    }
    #[cfg(not(windows))]
    {
        Ok(b64.to_string())
    }
}

#[cfg(windows)]
fn apply_sddl_dacl(path: &Path, sddl: &str) -> Result<(), String> {
    use std::os::windows::ffi::OsStrExt;
    use windows::Win32::Foundation::{BOOL, HLOCAL, LocalFree, WIN32_ERROR};
    use windows::Win32::Security::Authorization::{
        ConvertStringSecurityDescriptorToSecurityDescriptorW, SDDL_REVISION_1, SE_FILE_OBJECT,
        SetNamedSecurityInfoW,
    };
    use windows::Win32::Security::{
        ACL, DACL_SECURITY_INFORMATION, GetSecurityDescriptorDacl,
        PROTECTED_DACL_SECURITY_INFORMATION, PSECURITY_DESCRIPTOR,
    };
    use windows::core::PCWSTR;

    let sddl_wide: Vec<u16> = sddl.encode_utf16().chain(std::iter::once(0)).collect();
    let mut path_wide: Vec<u16> = path
        .as_os_str()
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();

    let mut sd = PSECURITY_DESCRIPTOR::default();
    unsafe {
        ConvertStringSecurityDescriptorToSecurityDescriptorW(
            PCWSTR(sddl_wide.as_ptr()),
            SDDL_REVISION_1,
            &mut sd,
            None,
        )
        .map_err(|e| format!("ConvertStringSecurityDescriptor: {e}"))?;

        let mut dacl_present = BOOL(0);
        let mut dacl: *mut ACL = std::ptr::null_mut();
        let mut dacl_defaulted = BOOL(0);
        let dacl_res =
            GetSecurityDescriptorDacl(sd, &mut dacl_present, &mut dacl, &mut dacl_defaulted);
        if dacl_res.is_err() || !dacl_present.as_bool() {
            let _ = LocalFree(HLOCAL(sd.0));
            return Err("GetSecurityDescriptorDacl failed".into());
        }

        let err = SetNamedSecurityInfoW(
            PCWSTR(path_wide.as_mut_ptr()),
            SE_FILE_OBJECT,
            DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION,
            None,
            None,
            Some(dacl),
            None,
        );
        let _ = LocalFree(HLOCAL(sd.0));
        if err != WIN32_ERROR(0) {
            return Err(format!("SetNamedSecurityInfoW failed: {:?}", err));
        }
    }
    let _ = sddl_wide.len();
    Ok(())
}

/// Applies a protected NTFS DACL on a directory (SYSTEM, Administrators, and directory owner retain full control; standard users cannot write).
pub fn harden_directory_acl(path: &Path, allow_users_read: bool) -> Result<(), String> {
    #[cfg(windows)]
    {
        let sddl = if allow_users_read {
            "D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;FA;;;OW)(A;OICI;FR;;;BU)"
        } else {
            "D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;FA;;;OW)"
        };
        apply_sddl_dacl(path, sddl)
    }
    #[cfg(not(windows))]
    {
        let _ = (path, allow_users_read);
        Ok(())
    }
}

/// Applies a protected NTFS DACL on a file (SYSTEM, Administrators, and file owner retain full control; standard users cannot write).
pub fn harden_file_acl(path: &Path, allow_users_read: bool) -> Result<(), String> {
    #[cfg(windows)]
    {
        let sddl = if allow_users_read {
            "D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FA;;;OW)(A;;FR;;;AU)"
        } else {
            "D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FA;;;OW)"
        };
        apply_sddl_dacl(path, sddl)
    }
    #[cfg(not(windows))]
    {
        let _ = (path, allow_users_read);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn harden_acls_keep_owner_rewrite_and_cleanup() {
        let dir = std::env::temp_dir().join(format!("bvdkkh-acl-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        harden_directory_acl(&dir, true).unwrap();
        let file = dir.join("settings.json");
        std::fs::write(&file, "{}").unwrap();
        harden_file_acl(&file, true).unwrap();
        std::fs::write(&file, "{\"ok\":true}").unwrap();
        assert_eq!(std::fs::read_to_string(&file).unwrap(), "{\"ok\":true}");
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
