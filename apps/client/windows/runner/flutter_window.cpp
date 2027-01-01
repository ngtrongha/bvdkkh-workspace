#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <mmsystem.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr UINT kWmTrayIcon = WM_APP + 101;
constexpr UINT kTrayIconId = 1;
constexpr UINT_PTR kIdTrayOpen = 1001;
constexpr UINT_PTR kIdTrayCheckUpdate = 1002;
constexpr UINT_PTR kIdTrayExit = 1003;
constexpr UINT_PTR kIdTraySupport = 1004;

constexpr int kHotkeySupportF8Id = 2001;
constexpr int kHotkeySupportCtrlAltHId = 2002;
constexpr int kHotkeySupportCtrlShiftHId = 2003;
constexpr int kHotkeyShowId = 2004;
constexpr int kHotkeyPrivacyId = 2005;

constexpr const char kSystemChannelNameUtf8[] = "vn.bvdkkh.message/desktop_system";
constexpr const wchar_t kRunRegKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr const wchar_t kRunRegValueName[] = L"BVDKKH-Workspace";

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  int required = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()), nullptr, 0);
  if (required <= 0) {
    return std::wstring();
  }
  std::wstring wide(static_cast<size_t>(required), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                        static_cast<int>(utf8.size()), wide.data(), required);
  return wide;
}

bool GetMapBool(const flutter::EncodableMap* map, const char* key,
                bool fallback) {
  if (map == nullptr) {
    return fallback;
  }
  auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) {
    return fallback;
  }
  if (const auto* val = std::get_if<bool>(&it->second)) {
    return *val;
  }
  return fallback;
}

std::string GetMapString(const flutter::EncodableMap* map, const char* key) {
  if (map == nullptr) {
    return std::string();
  }
  auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) {
    return std::string();
  }
  if (const auto* val = std::get_if<std::string>(&it->second)) {
    return *val;
  }
  return std::string();
}

void CopyTruncatedWide(wchar_t* dst, size_t dst_count, const wchar_t* src) {
  if (dst == nullptr || dst_count == 0) {
    return;
  }
  if (src == nullptr) {
    dst[0] = L'\0';
    return;
  }
  size_t i = 0;
  while (i + 1 < dst_count && src[i] != L'\0') {
    dst[i] = src[i];
    ++i;
  }
  dst[i] = L'\0';
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_minimized)
    : project_(project), start_minimized_(start_minimized) {
  wm_taskbar_created_ = ::RegisterWindowMessageW(L"TaskbarCreated");
  wm_show_existing_ = ::RegisterWindowMessageW(L"BVDKKH_WORKSPACE_SHOW_EXISTING");
}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetupSystemChannel();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::RegisterHotKey(hwnd, kHotkeySupportF8Id, MOD_NOREPEAT, VK_F8);
    ::RegisterHotKey(hwnd, kHotkeySupportCtrlAltHId,
                     MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'H');
    ::RegisterHotKey(hwnd, kHotkeySupportCtrlShiftHId,
                     MOD_CONTROL | MOD_SHIFT | MOD_NOREPEAT, 'H');
    ::RegisterHotKey(hwnd, kHotkeyShowId,
                     MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'B');
    ::RegisterHotKey(hwnd, kHotkeyPrivacyId,
                     MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'P');
  }

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (start_minimized_) {
      AddTrayIcon();
    } else {
      this->Show();
      if (run_in_background_) {
        AddTrayIcon();
      }
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::SetupSystemChannel() {
  system_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), kSystemChannelNameUtf8,
          &flutter::StandardMethodCodec::GetInstance());

  system_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto* args_map =
            std::get_if<flutter::EncodableMap>(call.arguments());
        const std::string& method = call.method_name();

        if (method == "setRunInBackground") {
          run_in_background_ = GetMapBool(args_map, "enabled", true);
          HWND hwnd = GetHandle();
          if (run_in_background_) {
            AddTrayIcon();
          } else if (hwnd != nullptr && ::IsWindowVisible(hwnd)) {
            RemoveTrayIcon();
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "setLaunchAtStartup") {
          bool enabled = GetMapBool(args_map, "enabled", false);
          bool minimized = GetMapBool(args_map, "minimized", true);
          bool ok = SetLaunchAtStartup(enabled, minimized);
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "getLaunchAtStartup") {
          result->Success(flutter::EncodableValue(GetLaunchAtStartup()));
        } else if (method == "showWindow") {
          bool urgent = GetMapBool(args_map, "urgent", false);
          RestoreAndShowWindow(urgent);
          result->Success(flutter::EncodableValue(true));
        } else if (method == "flashWindow") {
          bool start = GetMapBool(args_map, "start", false);
          FlashWindow(start);
          result->Success(flutter::EncodableValue(true));
        } else if (method == "setFullscreen") {
          bool enabled = GetMapBool(args_map, "enabled", false);
          SetFullscreen(enabled);
          result->Success(flutter::EncodableValue(true));
        } else if (method == "showTrayBalloon") {
          std::wstring title = Utf8ToWide(GetMapString(args_map, "title"));
          std::wstring message = Utf8ToWide(GetMapString(args_map, "message"));
          bool play_sound = GetMapBool(args_map, "playSound", false);
          if (title.empty()) {
            title = L"BVDKKH Workspace";
          }
          ShowTrayBalloon(title.c_str(), message.c_str(), play_sound);
          result->Success(flutter::EncodableValue(true));
        } else if (method == "startRingtone") {
          bool ok = StartNativeRingtone();
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "stopRingtone") {
          StopNativeRingtone();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "hideToTray") {
          if (is_fullscreen_) {
            SetFullscreen(false);
          }
          AddTrayIcon();
          HWND hwnd = GetHandle();
          if (hwnd != nullptr) {
            ::ShowWindow(hwnd, SW_HIDE);
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "quitApplication") {
          allow_real_close_ = true;
          RemoveTrayIcon();
          HWND hwnd = GetHandle();
          result->Success(flutter::EncodableValue(true));
          if (hwnd != nullptr) {
            ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
          }
        } else if (method == "setTrayTooltip") {
          std::string text = GetMapString(args_map, "text");
          UpdateTrayTooltip(text);
          result->Success(flutter::EncodableValue(true));
        } else if (method == "getStartupArgs") {
          flutter::EncodableMap out;
          out[flutter::EncodableValue("startedMinimized")] =
              flutter::EncodableValue(start_minimized_);
          result->Success(flutter::EncodableValue(out));
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::AddTrayIcon() {
  if (tray_icon_added_) {
    return;
  }
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }
  HINSTANCE instance = ::GetModuleHandleW(nullptr);
  HICON icon = static_cast<HICON>(
      ::LoadImageW(instance, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
                   ::GetSystemMetrics(SM_CXSMICON),
                   ::GetSystemMetrics(SM_CYSMICON), LR_DEFAULTCOLOR));
  if (icon == nullptr) {
    icon = ::LoadIconW(instance, MAKEINTRESOURCEW(IDI_APP_ICON));
  }

  nid_ = {};
  nid_.cbSize = sizeof(NOTIFYICONDATAW);
  nid_.hWnd = hwnd;
  nid_.uID = kTrayIconId;
  nid_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid_.uCallbackMessage = kWmTrayIcon;
  nid_.hIcon = icon;
  CopyTruncatedWide(nid_.szTip, ARRAYSIZE(nid_.szTip), L"BVDKKH-Workspace");

  if (::Shell_NotifyIconW(NIM_ADD, &nid_)) {
    tray_icon_added_ = true;
  }
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_icon_added_) {
    return;
  }
  ::Shell_NotifyIconW(NIM_DELETE, &nid_);
  tray_icon_added_ = false;
  if (nid_.hIcon != nullptr) {
    ::DestroyIcon(nid_.hIcon);
    nid_.hIcon = nullptr;
  }
}

void FlutterWindow::UpdateTrayTooltip(const std::string& utf8_text) {
  if (!tray_icon_added_) {
    return;
  }
  std::wstring wide = Utf8ToWide(utf8_text);
  if (wide.empty()) {
    wide = L"BVDKKH-Workspace";
  }
  nid_.uFlags = NIF_TIP;
  CopyTruncatedWide(nid_.szTip, ARRAYSIZE(nid_.szTip), wide.c_str());
  ::Shell_NotifyIconW(NIM_MODIFY, &nid_);
}

void FlutterWindow::ShowTrayBalloon(const wchar_t* title,
                                    const wchar_t* message,
                                    bool play_sound) {
  if (!tray_icon_added_) {
    AddTrayIcon();
  }
  if (!tray_icon_added_) {
    return;
  }
  NOTIFYICONDATAW balloon = nid_;
  balloon.uFlags = NIF_INFO;
  balloon.dwInfoFlags = play_sound ? NIIF_INFO : (NIIF_INFO | NIIF_NOSOUND);
  CopyTruncatedWide(balloon.szInfoTitle, ARRAYSIZE(balloon.szInfoTitle), title);
  CopyTruncatedWide(balloon.szInfo, ARRAYSIZE(balloon.szInfo), message);
  ::Shell_NotifyIconW(NIM_MODIFY, &balloon);
}

void FlutterWindow::ShowTrayContextMenu(HWND hwnd) {
  HMENU menu = ::CreatePopupMenu();
  if (menu == nullptr) {
    return;
  }
  ::AppendMenuW(menu, MF_STRING, kIdTrayOpen, L"M\u1edf BVDKKH Workspace");
  ::AppendMenuW(menu, MF_STRING, kIdTraySupport,
                L"B\u00e1o s\u1ef1 c\u1ed1 CNTT (F8)");
  ::AppendMenuW(menu, MF_STRING, kIdTrayCheckUpdate,
                L"Ki\u1ec3m tra c\u1eadp nh\u1eadt...");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kIdTrayExit,
                L"Tho\u00e1t ho\u00e0n to\u00e0n");
  ::SetMenuDefaultItem(menu, static_cast<UINT>(kIdTrayOpen), FALSE);

  POINT pt{};
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(hwnd);
  ::TrackPopupMenu(menu, TPM_RIGHTBUTTON | TPM_BOTTOMALIGN, pt.x, pt.y, 0, hwnd,
                   nullptr);
  ::PostMessageW(hwnd, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
}

void FlutterWindow::RestoreAndShowWindow(bool urgent) {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  } else {
    ::ShowWindow(hwnd, SW_SHOWNORMAL);
  }
  if (urgent) {
    ::SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    ::SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    ::BringWindowToTop(hwnd);
    ::SetForegroundWindow(hwnd);
    FlashWindow(true);
  } else {
    ::SetForegroundWindow(hwnd);
  }
}

void FlutterWindow::FlashWindow(bool start) {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }
  FLASHWINFO fwi{};
  fwi.cbSize = sizeof(FLASHWINFO);
  fwi.hwnd = hwnd;
  if (start) {
    fwi.dwFlags = FLASHW_ALL | FLASHW_TIMERNOFG;
    fwi.uCount = 0;
  } else {
    fwi.dwFlags = FLASHW_STOP;
    fwi.uCount = 0;
  }
  fwi.dwTimeout = 0;
  ::FlashWindowEx(&fwi);
}

void FlutterWindow::SetFullscreen(bool enabled) {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr || is_fullscreen_ == enabled) {
    return;
  }
  if (enabled) {
    saved_window_placement_.length = sizeof(WINDOWPLACEMENT);
    ::GetWindowPlacement(hwnd, &saved_window_placement_);
    saved_window_style_ =
        static_cast<DWORD>(::GetWindowLongPtrW(hwnd, GWL_STYLE));

    MONITORINFO mi{};
    mi.cbSize = sizeof(MONITORINFO);
    HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
    if (::GetMonitorInfoW(monitor, &mi)) {
      ::SetWindowLongPtrW(
          hwnd, GWL_STYLE,
          static_cast<LONG_PTR>(saved_window_style_ & ~WS_OVERLAPPEDWINDOW));
      ::SetWindowPos(hwnd, HWND_TOP, mi.rcMonitor.left, mi.rcMonitor.top,
                     mi.rcMonitor.right - mi.rcMonitor.left,
                     mi.rcMonitor.bottom - mi.rcMonitor.top,
                     SWP_NOOWNERZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
      is_fullscreen_ = true;
    }
  } else {
    ::SetWindowLongPtrW(hwnd, GWL_STYLE,
                        static_cast<LONG_PTR>(saved_window_style_));
    ::SetWindowPlacement(hwnd, &saved_window_placement_);
    ::SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                       SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    is_fullscreen_ = false;
  }
}

bool FlutterWindow::StartNativeRingtone() {
  wchar_t exe_path[MAX_PATH]{};
  DWORD len = ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) {
    return false;
  }
  std::wstring exe_dir(exe_path, len);
  size_t sep = exe_dir.find_last_of(L"\\/");
  if (sep == std::wstring::npos) {
    return false;
  }
  exe_dir.resize(sep);
  std::wstring wav_path =
      exe_dir + L"\\data\\flutter_assets\\assets\\sounds\\call_ringtone.wav";
  DWORD attrs = ::GetFileAttributesW(wav_path.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_DIRECTORY)) {
    return false;
  }
  BOOL ok = ::PlaySoundW(
      wav_path.c_str(), nullptr,
      SND_FILENAME | SND_ASYNC | SND_LOOP | SND_NODEFAULT);
  return ok != FALSE;
}

void FlutterWindow::StopNativeRingtone() {
  ::PlaySoundW(nullptr, nullptr, 0);
}

bool FlutterWindow::SetLaunchAtStartup(bool enabled, bool minimized) {
  HKEY key = nullptr;
  LSTATUS status = ::RegCreateKeyExW(
      HKEY_CURRENT_USER, kRunRegKey, 0, nullptr, REG_OPTION_NON_VOLATILE,
      KEY_SET_VALUE, nullptr, &key, nullptr);
  if (status != ERROR_SUCCESS) {
    return false;
  }

  bool ok = false;
  if (enabled) {
    wchar_t exe_path[MAX_PATH]{};
    DWORD len = ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
    if (len > 0 && len < MAX_PATH) {
      std::wstring value = L"\"";
      value += exe_path;
      value += L"\"";
      if (minimized) {
        value += L" --minimized";
      }
      DWORD byte_size =
          static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t));
      status = ::RegSetValueExW(
          key, kRunRegValueName, 0, REG_SZ,
          reinterpret_cast<const BYTE*>(value.c_str()), byte_size);
      ok = (status == ERROR_SUCCESS);
    }
  } else {
    status = ::RegDeleteValueW(key, kRunRegValueName);
    ok = (status == ERROR_SUCCESS || status == ERROR_FILE_NOT_FOUND);
  }

  ::RegCloseKey(key);
  return ok;
}

bool FlutterWindow::GetLaunchAtStartup() const {
  wchar_t buffer[MAX_PATH * 2]{};
  DWORD size = sizeof(buffer);
  LSTATUS status =
      ::RegGetValueW(HKEY_CURRENT_USER, kRunRegKey, kRunRegValueName,
                     RRF_RT_REG_SZ, nullptr, buffer, &size);
  return status == ERROR_SUCCESS && buffer[0] != L'\0';
}

void FlutterWindow::OnDestroy() {
  is_fullscreen_ = false;
  StopNativeRingtone();
  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::UnregisterHotKey(hwnd, kHotkeySupportF8Id);
    ::UnregisterHotKey(hwnd, kHotkeySupportCtrlAltHId);
    ::UnregisterHotKey(hwnd, kHotkeySupportCtrlShiftHId);
    ::UnregisterHotKey(hwnd, kHotkeyShowId);
    ::UnregisterHotKey(hwnd, kHotkeyPrivacyId);
  }
  RemoveTrayIcon();
  system_channel_.reset();

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  if (wm_show_existing_ != 0 && message == wm_show_existing_) {
    RestoreAndShowWindow();
    return 0;
  }

  if (wm_taskbar_created_ != 0 && message == wm_taskbar_created_) {
    if (run_in_background_ || !::IsWindowVisible(hwnd)) {
      tray_icon_added_ = false;
      AddTrayIcon();
    }
    return 0;
  }

  switch (message) {
    case WM_CLOSE:
      if (run_in_background_ && !allow_real_close_) {
        if (is_fullscreen_) {
          SetFullscreen(false);
        }
        AddTrayIcon();
        ::ShowWindow(hwnd, SW_HIDE);
        if (!minimized_balloon_shown_) {
          minimized_balloon_shown_ = true;
          ShowTrayBalloon(
              L"BVDKKH-Workspace",
              L"\u1ee8ng d\u1ee5ng \u0111ang ch\u1ea1y n\u1ec1n \u1edf khay "
              L"h\u1ec7 th\u1ed1ng \u0111\u1ec3 nh\u1eadn tin nh\u1eafn "
              L"v\u00e0 cu\u1ed9c g\u1ecdi.");
        }
        return 0;
      }
      RemoveTrayIcon();
      break;

    case kWmTrayIcon: {
      UINT tray_msg = static_cast<UINT>(lparam & 0xFFFF);
      if (tray_msg == WM_LBUTTONUP || tray_msg == WM_LBUTTONDBLCLK) {
        RestoreAndShowWindow();
      } else if (tray_msg == WM_RBUTTONUP || tray_msg == WM_CONTEXTMENU) {
        ShowTrayContextMenu(hwnd);
      }
      return 0;
    }

    case WM_HOTKEY: {
      if (wparam == kHotkeySupportF8Id || wparam == kHotkeySupportCtrlAltHId ||
          wparam == kHotkeySupportCtrlShiftHId) {
        RestoreAndShowWindow();
        if (system_channel_) {
          system_channel_->InvokeMethod("onOpenSupportDialog", nullptr);
        }
      } else if (wparam == kHotkeyShowId) {
        RestoreAndShowWindow();
      } else if (wparam == kHotkeyPrivacyId && system_channel_) {
        system_channel_->InvokeMethod("onTogglePrivacyCurtain", nullptr);
      }
      return 0;
    }

    case WM_COMMAND: {
      UINT_PTR cmd_id = static_cast<UINT_PTR>(LOWORD(wparam));
      if (cmd_id == kIdTrayOpen) {
        RestoreAndShowWindow();
        return 0;
      } else if (cmd_id == kIdTraySupport) {
        RestoreAndShowWindow();
        if (system_channel_) {
          system_channel_->InvokeMethod("onOpenSupportDialog", nullptr);
        }
        return 0;
      } else if (cmd_id == kIdTrayCheckUpdate) {
        RestoreAndShowWindow();
        if (system_channel_) {
          system_channel_->InvokeMethod("onTrayCheckUpdate", nullptr);
        }
        return 0;
      } else if (cmd_id == kIdTrayExit) {
        allow_real_close_ = true;
        RemoveTrayIcon();
        ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
        return 0;
      }
      break;
    }

    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
