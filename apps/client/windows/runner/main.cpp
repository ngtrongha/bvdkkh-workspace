#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cstdio>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

LONG WINAPI BvdkkhUnhandledExceptionFilter(EXCEPTION_POINTERS* info) {
  wchar_t local_app_data[MAX_PATH]{};
  DWORD env_len = ::GetEnvironmentVariableW(L"LOCALAPPDATA", local_app_data, MAX_PATH);
  if (env_len == 0 || env_len >= MAX_PATH) {
    return EXCEPTION_CONTINUE_SEARCH;
  }
  std::wstring log_path(local_app_data, env_len);
  log_path += L"\\BVDKKH-Workspace-crash.log";

  HANDLE file = ::CreateFileW(log_path.c_str(), FILE_APPEND_DATA,
                              FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                              OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return EXCEPTION_CONTINUE_SEARCH;
  }

  SYSTEMTIME st{};
  ::GetLocalTime(&st);

  DWORD code = 0;
  void* addr = nullptr;
  if (info != nullptr && info->ExceptionRecord != nullptr) {
    code = info->ExceptionRecord->ExceptionCode;
    addr = info->ExceptionRecord->ExceptionAddress;
  }

  wchar_t mod_path[MAX_PATH] = L"<unknown>";
  uintptr_t offset = reinterpret_cast<uintptr_t>(addr);
  HMODULE mod = nullptr;
  if (addr != nullptr &&
      ::GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                               GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                           reinterpret_cast<LPCWSTR>(addr), &mod) &&
      mod != nullptr) {
    if (::GetModuleFileNameW(mod, mod_path, MAX_PATH) == 0) {
      mod_path[0] = L'\0';
    }
    offset = reinterpret_cast<uintptr_t>(addr) -
             reinterpret_cast<uintptr_t>(mod);
  }

  char mod_utf8[MAX_PATH * 3]{};
  ::WideCharToMultiByte(CP_UTF8, 0, mod_path, -1, mod_utf8,
                        static_cast<int>(sizeof(mod_utf8)), nullptr, nullptr);

  char line[1024]{};
  int written = std::snprintf(
      line, sizeof(line),
      "[%04u-%02u-%02u %02u:%02u:%02u.%03u] code=0x%08lX addr=0x%p "
      "offset=0x%llX module=%s\r\n",
      st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond,
      st.wMilliseconds, static_cast<unsigned long>(code), addr,
      static_cast<unsigned long long>(offset), mod_utf8);
  if (written > 0) {
    DWORD bytes_to_write =
        written < static_cast<int>(sizeof(line))
            ? static_cast<DWORD>(written)
            : static_cast<DWORD>(sizeof(line) - 1);
    DWORD bytes_written = 0;
    ::WriteFile(file, line, bytes_to_write, &bytes_written, nullptr);
  }
  ::CloseHandle(file);
  return EXCEPTION_CONTINUE_SEARCH;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  ::SetUnhandledExceptionFilter(BvdkkhUnhandledExceptionFilter);
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  bool start_minimized = false;
  bool after_update = false;
  for (const auto& arg : command_line_arguments) {
    if (arg == "--minimized") {
      start_minimized = true;
    } else if (arg == "--after-update") {
      after_update = true;
    }
  }

  HANDLE single_instance_mutex = nullptr;
  const int max_attempts = after_update ? 20 : 1;
  for (int attempt = 0; attempt < max_attempts; ++attempt) {
    single_instance_mutex =
        ::CreateMutexW(nullptr, TRUE, L"Local\\BVDKKH_Workspace_SingleInstance_Mutex");
    if (single_instance_mutex != nullptr &&
        ::GetLastError() == ERROR_ALREADY_EXISTS) {
      if (after_update && attempt + 1 < max_attempts) {
        ::CloseHandle(single_instance_mutex);
        single_instance_mutex = nullptr;
        ::Sleep(250);
        continue;
      }
      HWND existing = ::FindWindowW(L"BVDKKH_WORKSPACE_WIN32_WINDOW", nullptr);
      if (existing != nullptr) {
        UINT wm_show = ::RegisterWindowMessageW(L"BVDKKH_WORKSPACE_SHOW_EXISTING");
        ::PostMessageW(existing, wm_show, 0, 0);
      }
      ::CloseHandle(single_instance_mutex);
      ::CoUninitialize();
      return EXIT_SUCCESS;
    }
    break;
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, start_minimized);
  RECT work_area{};
  int win_width = 1360;
  int win_height = 820;
  int origin_x = 10;
  int origin_y = 10;
  if (::SystemParametersInfo(SPI_GETWORKAREA, 0, &work_area, 0)) {
    int work_w = work_area.right - work_area.left;
    int work_h = work_area.bottom - work_area.top;
    if (win_width > work_w - 20) win_width = work_w - 20;
    if (win_height > work_h - 20) win_height = work_h - 20;
    origin_x = work_area.left + (work_w - win_width) / 2;
    origin_y = work_area.top + (work_h - win_height) / 2;
    if (origin_x < 10) origin_x = 10;
    if (origin_y < 10) origin_y = 10;
  }
  Win32Window::Point origin(origin_x, origin_y);
  Win32Window::Size size(win_width, win_height);
  if (!window.Create(L"BVDKKH Workspace \u2014 B\u1ec7nh vi\u1ec7n \u0110a khoa Kh\u00e1nh H\u00f2a", origin, size)) {
    if (single_instance_mutex != nullptr) {
      ::CloseHandle(single_instance_mutex);
    }
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (single_instance_mutex != nullptr) {
    ::CloseHandle(single_instance_mutex);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
