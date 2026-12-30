//! CLI argument parser for `workspace-host.exe`.

use std::path::PathBuf;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum HostMode {
    Service,
    Host,
    InstallService,
    Uninstall,
    Update {
        payload_dir: PathBuf,
        from_job: bool,
    },
    GetId,
    SetPassword(String),
    SetUnlockPin(String),
    Support,
    Connect(String),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CliArgs {
    pub mode: HostMode,
    pub data_dir: PathBuf,
    pub api_base: String,
    pub api_base_explicit: bool,
    pub signal_url: Option<String>,
    pub relay_url: Option<String>,
    pub session_password: Option<String>,
    pub synthetic: bool,
    pub once: bool,
    pub portable: bool,
    pub no_wallpaper: bool,
    pub no_wol: bool,
    pub launcher_exe: Option<PathBuf>,
    pub device_code: Option<String>,
}

pub type HostCliArgs = CliArgs;

impl Default for CliArgs {
    fn default() -> Self {
        Self {
            mode: HostMode::Host,
            data_dir: default_data_dir(),
            api_base: "https://172.16.3.28".to_string(),
            api_base_explicit: false,
            signal_url: None,
            relay_url: None,
            session_password: None,
            synthetic: false,
            once: false,
            portable: false,
            no_wallpaper: false,
            no_wol: false,
            launcher_exe: None,
            device_code: None,
        }
    }
}

pub fn default_data_dir() -> PathBuf {
    #[cfg(windows)]
    {
        PathBuf::from(r"C:\ProgramData\BVDKKH-Workspace")
    }
    #[cfg(not(windows))]
    {
        std::env::temp_dir().join("bvdkkh-workspace")
    }
}

pub fn parse_cli_args<I, S>(args: I) -> Result<CliArgs, String>
where
    I: IntoIterator<Item = S>,
    S: AsRef<str>,
{
    let mut parsed = CliArgs::default();
    let list: Vec<String> = args.into_iter().map(|s| s.as_ref().to_string()).collect();
    let mut i = 0;
    let mut from_job = false;
    let mut update_payload: Option<PathBuf> = None;
    let mut explicit_mode: Option<HostMode> = None;
    let mut password_arg: Option<String> = None;

    while i < list.len() {
        match list[i].as_str() {
            "--service" => explicit_mode = Some(HostMode::Service),
            "--host" => explicit_mode = Some(HostMode::Host),
            "--install-service" => explicit_mode = Some(HostMode::InstallService),
            "--uninstall" => explicit_mode = Some(HostMode::Uninstall),
            "--get-id" => explicit_mode = Some(HostMode::GetId),
            "--support" => explicit_mode = Some(HostMode::Support),
            "--from-job" => from_job = true,
            "--synthetic" => parsed.synthetic = true,
            "--once" => parsed.once = true,
            "--portable" => parsed.portable = true,
            "--no-wallpaper" => parsed.no_wallpaper = true,
            "--no-wol" => parsed.no_wol = true,
            "--launcher-exe" => {
                i += 1;
                let p = list.get(i).ok_or("--launcher-exe requires a path")?;
                parsed.launcher_exe = Some(PathBuf::from(p));
            }
            "--update" => {
                i += 1;
                let p = list.get(i).ok_or("--update requires a path")?;
                update_payload = Some(PathBuf::from(p));
            }
            "--password" => {
                i += 1;
                let pw = list.get(i).ok_or("--password requires a value")?;
                password_arg = Some(pw.clone());
            }
            "--set-unlock-pin" => {
                i += 1;
                let pin = list.get(i).ok_or("--set-unlock-pin requires a value")?;
                explicit_mode = Some(HostMode::SetUnlockPin(pin.clone()));
            }
            "--connect" => {
                i += 1;
                let id = list.get(i).ok_or("--connect requires a device_code")?;
                explicit_mode = Some(HostMode::Connect(id.clone()));
            }
            "--data-dir" => {
                i += 1;
                let dir = list.get(i).ok_or("--data-dir requires a path")?;
                parsed.data_dir = PathBuf::from(dir);
            }
            "--api-base" => {
                i += 1;
                let url = list.get(i).ok_or("--api-base requires a URL")?;
                parsed.api_base = url.clone();
                parsed.api_base_explicit = true;
            }
            "--signal-url" => {
                i += 1;
                let url = list
                    .get(i)
                    .ok_or("--signal-url requires a URL or host:port")?;
                parsed.signal_url = Some(url.clone());
            }
            "--relay-url" => {
                i += 1;
                let url = list
                    .get(i)
                    .ok_or("--relay-url requires a URL or host:port")?;
                parsed.relay_url = Some(url.clone());
            }
            "--device-code" => {
                i += 1;
                let code = list.get(i).ok_or("--device-code requires a value")?;
                parsed.device_code = Some(code.clone());
            }
            other if other.starts_with('-') => {
                return Err(format!("Unknown CLI flag: {other}"));
            }
            _ => {}
        }
        i += 1;
    }

    if let Some(payload_dir) = update_payload {
        parsed.mode = HostMode::Update {
            payload_dir,
            from_job,
        };
        parsed.session_password = password_arg;
    } else if let Some(mode) = explicit_mode {
        parsed.mode = mode;
        parsed.session_password = password_arg;
    } else if let Some(pw) = password_arg {
        let daemon_flags = parsed.signal_url.is_some()
            || parsed.relay_url.is_some()
            || parsed.synthetic
            || parsed.once
            || parsed.device_code.is_some();
        if daemon_flags {
            parsed.mode = HostMode::Host;
            parsed.session_password = Some(pw);
        } else {
            parsed.mode = HostMode::SetPassword(pw);
        }
    }

    Ok(parsed)
}
