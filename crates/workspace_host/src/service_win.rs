//! Windows Service (`BVDKKH-Workspace`) lifecycle helpers and real SCM dispatcher.

pub const SERVICE_NAME: &str = "BVDKKH-Workspace";
pub const SERVICE_DISPLAY_NAME: &str = "BVDKKH Workspace Service";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ServiceAction {
    Install,
    Uninstall,
    Start,
    Stop,
}

#[cfg(windows)]
pub fn run_sc_action(
    action: ServiceAction,
    exe_path: Option<&std::path::Path>,
) -> Result<(), String> {
    let mut cmd = std::process::Command::new(workspace_agent::win_acl::system32_exe("sc.exe"));
    match action {
        ServiceAction::Install => {
            let bin = exe_path
                .map(|p| p.to_string_lossy().to_string())
                .unwrap_or_else(|| {
                    r"C:\Program Files\BVDKKH-Workspace\workspace-host.exe".to_string()
                });
            let bin_arg = format!("\"{}\" --service", bin);
            cmd.args([
                "create",
                SERVICE_NAME,
                "binPath=",
                &bin_arg,
                "start=",
                "auto",
            ]);
        }
        ServiceAction::Uninstall => {
            cmd.args(["delete", SERVICE_NAME]);
        }
        ServiceAction::Start => {
            cmd.args(["start", SERVICE_NAME]);
        }
        ServiceAction::Stop => {
            cmd.args(["stop", SERVICE_NAME]);
        }
    }
    let out = cmd.output().map_err(|e| e.to_string())?;
    if out.status.success() {
        Ok(())
    } else {
        Err(String::from_utf8_lossy(&out.stderr).trim().to_string())
    }
}

#[cfg(not(windows))]
pub fn run_sc_action(
    _action: ServiceAction,
    _exe_path: Option<&std::path::Path>,
) -> Result<(), String> {
    Ok(())
}

#[cfg(windows)]
pub fn is_service_installed() -> bool {
    use windows::Win32::System::Services::{
        CloseServiceHandle, OpenSCManagerW, OpenServiceW, SC_MANAGER_CONNECT, SERVICE_QUERY_STATUS,
    };
    use windows::core::PCWSTR;

    let w_name: Vec<u16> = SERVICE_NAME
        .encode_utf16()
        .chain(std::iter::once(0))
        .collect();
    unsafe {
        let Ok(scm) = OpenSCManagerW(PCWSTR::null(), PCWSTR::null(), SC_MANAGER_CONNECT) else {
            return false;
        };
        let svc = OpenServiceW(scm, PCWSTR(w_name.as_ptr()), SERVICE_QUERY_STATUS);
        let ok = match svc {
            Ok(h) => {
                let _ = CloseServiceHandle(h);
                true
            }
            Err(_) => false,
        };
        let _ = CloseServiceHandle(scm);
        ok
    }
}

#[cfg(not(windows))]
pub fn is_service_installed() -> bool {
    false
}

#[cfg(windows)]
pub fn is_service_running() -> bool {
    use windows::Win32::System::Services::{
        CloseServiceHandle, OpenSCManagerW, OpenServiceW, QueryServiceStatus, SC_MANAGER_CONNECT,
        SERVICE_QUERY_STATUS, SERVICE_RUNNING, SERVICE_STATUS,
    };
    use windows::core::PCWSTR;

    let w_name: Vec<u16> = SERVICE_NAME
        .encode_utf16()
        .chain(std::iter::once(0))
        .collect();
    unsafe {
        let Ok(scm) = OpenSCManagerW(PCWSTR::null(), PCWSTR::null(), SC_MANAGER_CONNECT) else {
            return false;
        };
        let running = match OpenServiceW(scm, PCWSTR(w_name.as_ptr()), SERVICE_QUERY_STATUS) {
            Ok(h) => {
                let mut status = SERVICE_STATUS::default();
                let ok = QueryServiceStatus(h, &mut status).is_ok()
                    && status.dwCurrentState == SERVICE_RUNNING;
                let _ = CloseServiceHandle(h);
                ok
            }
            Err(_) => false,
        };
        let _ = CloseServiceHandle(scm);
        running
    }
}

#[cfg(not(windows))]
pub fn is_service_running() -> bool {
    false
}

/// Runs `start_fn` under the Windows Service Control Manager (SCM).
///
/// Returns `Err(...)` cleanly when not launched by SCM
/// (e.g. `ERROR_FAILED_SERVICE_CONTROLLER_CONNECT` / 1063), allowing callers
/// to fall back to a foreground daemon loop.
#[cfg(windows)]
pub fn run_as_windows_service<F>(start_fn: F) -> Result<(), String>
where
    F: FnOnce(tokio::sync::watch::Receiver<bool>) + Send + 'static,
{
    use std::ffi::c_void;
    use std::sync::atomic::{AtomicIsize, Ordering};
    use std::sync::{Mutex, OnceLock};
    use tokio::sync::watch;
    use windows::Win32::Foundation::{ERROR_CALL_NOT_IMPLEMENTED, NO_ERROR};
    use windows::Win32::System::Services::{
        RegisterServiceCtrlHandlerExW, SERVICE_ACCEPT_SHUTDOWN, SERVICE_ACCEPT_STOP,
        SERVICE_CONTROL_INTERROGATE, SERVICE_CONTROL_SHUTDOWN, SERVICE_CONTROL_STOP,
        SERVICE_RUNNING, SERVICE_START_PENDING, SERVICE_STATUS, SERVICE_STATUS_CURRENT_STATE,
        SERVICE_STATUS_HANDLE, SERVICE_STOP_PENDING, SERVICE_STOPPED, SERVICE_TABLE_ENTRYW,
        SERVICE_WIN32_OWN_PROCESS, SetServiceStatus, StartServiceCtrlDispatcherW,
    };
    use windows::core::{PWSTR, w};

    type StartFn = Box<dyn FnOnce(watch::Receiver<bool>) + Send + 'static>;

    static START_FN: OnceLock<Mutex<Option<StartFn>>> = OnceLock::new();
    static SHUTDOWN_TX: OnceLock<Mutex<Option<watch::Sender<bool>>>> = OnceLock::new();
    static STATUS_HANDLE: AtomicIsize = AtomicIsize::new(0);

    unsafe fn set_status(state: SERVICE_STATUS_CURRENT_STATE, controls: u32, wait_hint: u32) {
        unsafe {
            let raw = STATUS_HANDLE.load(Ordering::Acquire);
            if raw == 0 {
                return;
            }
            let handle = SERVICE_STATUS_HANDLE(raw as *mut c_void);
            let status = SERVICE_STATUS {
                dwServiceType: SERVICE_WIN32_OWN_PROCESS,
                dwCurrentState: state,
                dwControlsAccepted: controls,
                dwWin32ExitCode: NO_ERROR.0,
                dwServiceSpecificExitCode: 0,
                dwCheckPoint: 0,
                dwWaitHint: wait_hint,
            };
            let _ = SetServiceStatus(handle, &status);
        }
    }

    unsafe extern "system" fn ctrl_handler(
        control: u32,
        _event_type: u32,
        _event_data: *mut c_void,
        _context: *mut c_void,
    ) -> u32 {
        unsafe {
            match control {
                SERVICE_CONTROL_STOP | SERVICE_CONTROL_SHUTDOWN => {
                    set_status(SERVICE_STOP_PENDING, 0, 5_000);
                    if let Some(mtx) = SHUTDOWN_TX.get()
                        && let Ok(guard) = mtx.lock()
                        && let Some(ref tx) = *guard
                    {
                        let _ = tx.send(true);
                    }
                    NO_ERROR.0
                }
                SERVICE_CONTROL_INTERROGATE => NO_ERROR.0,
                _ => ERROR_CALL_NOT_IMPLEMENTED.0,
            }
        }
    }

    unsafe extern "system" fn service_main(_argc: u32, _argv: *mut PWSTR) {
        unsafe {
            let handle = match RegisterServiceCtrlHandlerExW(
                w!("BVDKKH-Workspace"),
                Some(ctrl_handler),
                None,
            ) {
                Ok(h) => h,
                Err(err) => {
                    tracing::error!(%err, "RegisterServiceCtrlHandlerExW failed");
                    return;
                }
            };
            STATUS_HANDLE.store(handle.0 as isize, Ordering::Release);
            set_status(SERVICE_START_PENDING, 0, 5_000);

            let (tx, rx) = watch::channel(false);
            let slot = SHUTDOWN_TX.get_or_init(|| Mutex::new(None));
            if let Ok(mut guard) = slot.lock() {
                *guard = Some(tx);
            }

            set_status(
                SERVICE_RUNNING,
                SERVICE_ACCEPT_STOP | SERVICE_ACCEPT_SHUTDOWN,
                0,
            );

            let maybe_fn = START_FN
                .get()
                .and_then(|mtx| mtx.lock().ok())
                .and_then(|mut guard| guard.take());
            if let Some(run) = maybe_fn {
                run(rx);
            }

            set_status(SERVICE_STOPPED, 0, 0);
            STATUS_HANDLE.store(0, Ordering::Release);
        }
    }

    let slot = START_FN.get_or_init(|| Mutex::new(None));
    {
        let mut guard = slot
            .lock()
            .map_err(|_| "SCM start callback mutex poisoned".to_string())?;
        *guard = Some(Box::new(start_fn));
    }

    let mut svc_name: Vec<u16> = SERVICE_NAME
        .encode_utf16()
        .chain(std::iter::once(0))
        .collect();
    let table = [
        SERVICE_TABLE_ENTRYW {
            lpServiceName: PWSTR(svc_name.as_mut_ptr()),
            lpServiceProc: Some(service_main),
        },
        SERVICE_TABLE_ENTRYW::default(),
    ];

    unsafe {
        StartServiceCtrlDispatcherW(table.as_ptr()).map_err(|e| {
            format!("StartServiceCtrlDispatcherW failed (not running under SCM?): {e}")
        })
    }
}

#[cfg(not(windows))]
pub fn run_as_windows_service<F>(_start_fn: F) -> Result<(), String>
where
    F: FnOnce(tokio::sync::watch::Receiver<bool>) + Send + 'static,
{
    Err("Windows SCM is only available on Windows".to_string())
}

#[cfg(windows)]
fn sleep_or_shutdown(shutdown_rx: &tokio::sync::watch::Receiver<bool>, total_ms: u64) -> bool {
    let mut elapsed = 0u64;
    while elapsed < total_ms {
        if *shutdown_rx.borrow() {
            return true;
        }
        let step = (total_ms - elapsed).min(250);
        std::thread::sleep(std::time::Duration::from_millis(step));
        elapsed += step;
    }
    *shutdown_rx.borrow()
}

/// Supervises a child `workspace-host.exe --host` process inside the active interactive
/// Windows console session (`WTSGetActiveConsoleSessionId`) so DXGI/GDI screen capture
/// and `SendInput` work reliably while the Windows Service runs in Session 0.
#[cfg(windows)]
pub fn run_service_session_supervisor(
    exe_path: &std::path::Path,
    child_args: &[String],
    shutdown_rx: tokio::sync::watch::Receiver<bool>,
) -> Result<(), String> {
    use windows::Win32::Foundation::{CloseHandle, HANDLE, WAIT_OBJECT_0};
    use windows::Win32::Security::{
        DuplicateTokenEx, SecurityImpersonation, SetTokenInformation, TOKEN_ALL_ACCESS,
        TokenPrimary, TokenSessionId,
    };
    use windows::Win32::System::JobObjects::{
        AssignProcessToJobObject, CreateJobObjectW, JOB_OBJECT_LIMIT_BREAKAWAY_OK,
        JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE, JOBOBJECT_EXTENDED_LIMIT_INFORMATION,
        JobObjectExtendedLimitInformation, SetInformationJobObject,
    };
    use windows::Win32::System::RemoteDesktop::WTSGetActiveConsoleSessionId;
    use windows::Win32::System::Threading::{
        CREATE_NO_WINDOW, CreateProcessAsUserW, GetCurrentProcess, OpenProcessToken,
        PROCESS_INFORMATION, STARTUPINFOW, TerminateProcess, WaitForSingleObject,
    };
    use windows::core::{PCWSTR, PWSTR};

    struct ChildProc {
        session_id: u32,
        process: HANDLE,
        job: HANDLE,
    }

    unsafe fn close_child(child: &mut Option<ChildProc>, terminate: bool) {
        unsafe {
            if let Some(c) = child.take() {
                if terminate {
                    let _ = TerminateProcess(c.process, 0);
                }
                let _ = CloseHandle(c.process);
                if !c.job.is_invalid() {
                    let _ = CloseHandle(c.job);
                }
            }
        }
    }

    unsafe fn spawn_in_session(
        exe_path: &std::path::Path,
        child_args: &[String],
        session_id: u32,
    ) -> Result<ChildProc, String> {
        unsafe {
            let mut self_tok = HANDLE::default();
            OpenProcessToken(GetCurrentProcess(), TOKEN_ALL_ACCESS, &mut self_tok)
                .map_err(|e| format!("OpenProcessToken: {e}"))?;

            let mut primary_tok = HANDLE::default();
            let dup_res = DuplicateTokenEx(
                self_tok,
                TOKEN_ALL_ACCESS,
                None,
                SecurityImpersonation,
                TokenPrimary,
                &mut primary_tok,
            );
            let _ = CloseHandle(self_tok);
            dup_res.map_err(|e| format!("DuplicateTokenEx: {e}"))?;

            let set_res = SetTokenInformation(
                primary_tok,
                TokenSessionId,
                &session_id as *const u32 as *const _,
                std::mem::size_of::<u32>() as u32,
            );
            if let Err(e) = set_res {
                let _ = CloseHandle(primary_tok);
                return Err(format!("SetTokenInformation(TokenSessionId): {e}"));
            }

            let mut cmd_line = format!("\"{}\"", exe_path.display());
            for arg in child_args {
                cmd_line.push(' ');
                if arg.contains(' ') || arg.is_empty() {
                    cmd_line.push('"');
                    cmd_line.push_str(arg);
                    cmd_line.push('"');
                } else {
                    cmd_line.push_str(arg);
                }
            }
            let mut w_cmd: Vec<u16> = cmd_line.encode_utf16().chain(Some(0)).collect();
            let mut w_desk: Vec<u16> = "winsta0\\default".encode_utf16().chain(Some(0)).collect();

            let si = STARTUPINFOW {
                cb: std::mem::size_of::<STARTUPINFOW>() as u32,
                lpDesktop: PWSTR(w_desk.as_mut_ptr()),
                ..Default::default()
            };
            let mut pi = PROCESS_INFORMATION::default();
            let create_res = CreateProcessAsUserW(
                primary_tok,
                PCWSTR::null(),
                PWSTR(w_cmd.as_mut_ptr()),
                None,
                None,
                false,
                CREATE_NO_WINDOW,
                None,
                PCWSTR::null(),
                &si,
                &mut pi,
            );
            let _ = CloseHandle(primary_tok);
            create_res.map_err(|e| format!("CreateProcessAsUserW(session={session_id}): {e}"))?;
            let _ = CloseHandle(pi.hThread);

            let job = CreateJobObjectW(None, None).unwrap_or_default();
            if !job.is_invalid() {
                let mut info = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
                info.BasicLimitInformation.LimitFlags =
                    JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_BREAKAWAY_OK;
                let _ = SetInformationJobObject(
                    job,
                    JobObjectExtendedLimitInformation,
                    &info as *const _ as *const _,
                    std::mem::size_of::<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>() as u32,
                );
                let _ = AssignProcessToJobObject(job, pi.hProcess);
            }

            Ok(ChildProc {
                session_id,
                process: pi.hProcess,
                job,
            })
        }
    }

    let mut active_child: Option<ChildProc> = None;
    loop {
        if *shutdown_rx.borrow() {
            unsafe { close_child(&mut active_child, true) };
            return Ok(());
        }

        let active_sid = unsafe { WTSGetActiveConsoleSessionId() };
        if active_sid == u32::MAX || active_sid == 0 {
            if sleep_or_shutdown(&shutdown_rx, 1500) {
                unsafe { close_child(&mut active_child, true) };
                return Ok(());
            }
            continue;
        }

        if let Some(ref child) = active_child {
            if child.session_id == active_sid {
                let wait = unsafe { WaitForSingleObject(child.process, 500) };
                if wait == WAIT_OBJECT_0 {
                    tracing::warn!(
                        session_id = active_sid,
                        "Session host exited; restarting after debounce"
                    );
                    unsafe { close_child(&mut active_child, false) };
                    if sleep_or_shutdown(&shutdown_rx, 1500) {
                        return Ok(());
                    }
                }
                continue;
            }
            // Session switched (e.g. Fast User Switching): debounce before migrating.
            if sleep_or_shutdown(&shutdown_rx, 1500) {
                unsafe { close_child(&mut active_child, true) };
                return Ok(());
            }
            let recheck_sid = unsafe { WTSGetActiveConsoleSessionId() };
            if recheck_sid != active_sid {
                continue;
            }
            tracing::info!(
                old_session = child.session_id,
                new_session = active_sid,
                "Active console session changed; migrating host child"
            );
            unsafe { close_child(&mut active_child, true) };
        }

        // Brief debounce before spawning into active session (Lỗi 11 guard).
        if sleep_or_shutdown(&shutdown_rx, 1500) {
            return Ok(());
        }
        let confirmed_sid = unsafe { WTSGetActiveConsoleSessionId() };
        if confirmed_sid == u32::MAX || confirmed_sid == 0 {
            continue;
        }

        match unsafe { spawn_in_session(exe_path, child_args, confirmed_sid) } {
            Ok(child) => {
                tracing::info!(
                    session_id = confirmed_sid,
                    "Spawned interactive host in active session"
                );
                active_child = Some(child);
            }
            Err(err) => {
                return Err(err);
            }
        }
    }
}

#[cfg(not(windows))]
pub fn run_service_session_supervisor(
    _exe_path: &std::path::Path,
    _child_args: &[String],
    _shutdown_rx: tokio::sync::watch::Receiver<bool>,
) -> Result<(), String> {
    Err("Windows session supervisor is only available on Windows".to_string())
}
