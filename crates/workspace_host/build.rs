fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    println!("cargo:rerun-if-changed=Cargo.toml");
    println!("cargo:rerun-if-changed=../../Cargo.toml");
    println!("cargo:rerun-if-changed=../../tools/auto-installer/icon.ico");

    #[cfg(target_os = "windows")]
    {
        if std::env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc") {
            let Some(rc_exe) = find_rc_exe() else {
                println!(
                    "cargo:warning=rc.exe not found; skipping workspace-host icon & version resources"
                );
                return;
            };

            let icon = std::path::Path::new("../../tools/auto-installer/icon.ico");
            let icon_line = icon
                .canonicalize()
                .ok()
                .map(|icon_abs| {
                    let icon_clean = icon_abs.to_string_lossy();
                    let icon_no_prefix = icon_clean.strip_prefix(r"\\?\").unwrap_or(&icon_clean);
                    let icon_escaped = icon_no_prefix.replace('\\', "\\\\");
                    format!("1 ICON \"{icon_escaped}\"\n")
                })
                .unwrap_or_default();

            let pkg_ver =
                std::env::var("CARGO_PKG_VERSION").unwrap_or_else(|_| "1.0.2".to_string());
            let ver_nums: Vec<u16> = pkg_ver
                .split(['-', '+'])
                .next()
                .unwrap_or(&pkg_ver)
                .split('.')
                .take(3)
                .filter_map(|p| p.parse::<u16>().ok())
                .collect();
            let v_maj = ver_nums.first().copied().unwrap_or(1);
            let v_min = ver_nums.get(1).copied().unwrap_or(0);
            let v_pat = ver_nums.get(2).copied().unwrap_or(0);
            let ver_comma = format!("{v_maj},{v_min},{v_pat},0");
            let ver_dot = format!("{v_maj}.{v_min}.{v_pat}.0");

            let rc_content = format!(
                r#"#pragma code_page(65001)
{icon_line}
1 VERSIONINFO
 FILEVERSION {ver_comma}
 PRODUCTVERSION {ver_comma}
 FILEFLAGSMASK 0x3fL
 FILEFLAGS 0x0L
 FILEOS 0x40004L
 FILETYPE 0x1L
 FILESUBTYPE 0x0L
BEGIN
    BLOCK "StringFileInfo"
    BEGIN
        BLOCK "040904b0"
        BEGIN
            VALUE "CompanyName", "Bệnh viện Đa khoa tỉnh Khánh Hòa\0"
            VALUE "FileDescription", "BVDKKH Workspace Host Service\0"
            VALUE "FileVersion", "{ver_dot}\0"
            VALUE "InternalName", "workspace-host\0"
            VALUE "LegalCopyright", "Copyright (C) 2026 BVĐKKH. All rights reserved.\0"
            VALUE "OriginalFilename", "workspace-host.exe\0"
            VALUE "ProductName", "BVDKKH Workspace\0"
            VALUE "ProductVersion", "{pkg_ver}\0"
        END
    END
    BLOCK "VarFileInfo"
    BEGIN
        VALUE "Translation", 0x0409, 1200
    END
END
"#
            );

            let out_dir = std::env::var("OUT_DIR").unwrap();
            let rc_path = std::path::Path::new(&out_dir).join("host_resources.rc");
            let res_path = std::path::Path::new(&out_dir).join("host_resources.res");
            if std::fs::write(&rc_path, rc_content.as_bytes()).is_err() {
                return;
            }
            let status = std::process::Command::new(rc_exe)
                .args(["/nologo", "/c65001", "/fo"])
                .arg(&res_path)
                .arg(&rc_path)
                .status();
            if status.is_ok_and(|s| s.success()) {
                println!("cargo:rustc-link-arg-bins={}", res_path.display());
            } else {
                println!("cargo:warning=rc.exe failed to compile host_resources.rc");
            }
        }
    }
}

#[cfg(target_os = "windows")]
fn find_rc_exe() -> Option<std::path::PathBuf> {
    if let Ok(out) = std::process::Command::new("where.exe")
        .arg("rc.exe")
        .output()
        && out.status.success()
        && let Some(line) = String::from_utf8_lossy(&out.stdout).lines().next()
    {
        let p = std::path::PathBuf::from(line.trim());
        if p.exists() {
            return Some(p);
        }
    }
    let kits = std::path::Path::new(r"C:\Program Files (x86)\Windows Kits\10\bin");
    if let Ok(entries) = std::fs::read_dir(kits) {
        let mut dirs: Vec<_> = entries.flatten().map(|e| e.path()).collect();
        dirs.sort();
        dirs.reverse();
        for d in dirs {
            let cand = d.join("x64").join("rc.exe");
            if cand.exists() {
                return Some(cand);
            }
        }
    }
    None
}
