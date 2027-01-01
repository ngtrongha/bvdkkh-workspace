---
name: error-prevention
version: 1.0.0
priority: P0
trigger: always_on
description: Quy tắc phòng ngừa lỗi, lưu trữ sự cố kỹ thuật và bài học kinh nghiệm để ngăn chặn lỗi tái diễn trong tương lai.
---

# Quy tắc Phòng ngừa Lỗi & Lưu trữ Sự cố (Error Prevention & Knowledge Retention)

> **QUY TẮC BẮT BUỘC (P0)**:
> 1. Mỗi khi phát hiện, chẩn đoán hoặc sửa xong một lỗi (đặc biệt là các lỗi có xu hướng tái diễn, lỗi do cập nhật upstream, lỗi kết nối mạng, lỗi cài đặt Windows), **BẮT BUỘC PHẢI GHI NHẬN LẠI VÀO TÀI LIỆU NÀY** và đồng bộ sang `.agents/memory/error-patterns.md`.
> 2. Trước khi sửa lỗi hoặc đồng bộ mã nguồn, AI **BẮT BUỘC PHẢI TRA CỨU** danh mục này để không lặp lại lỗi cũ.

---

## 📋 Cấu trúc tiêu chuẩn của một bản ghi lỗi

Mỗi sự cố phải được ghi chép đầy đủ 4 trường thông tin:
1. **Triệu chứng (Symptom)**: Dấu hiệu nhận biết, biểu hiện từ người dùng, log lỗi, thông báo lỗi.
2. **Nguyên nhân gốc rễ (Root Cause)**: Phân tích kỹ thuật chi tiết tại sao xảy ra lỗi ở tầng mã nguồn, kiến trúc hoặc môi trường.
3. **Giải pháp triệt để (Resolution)**: File, hàm, lệnh hoặc cách sửa đổi cụ thể đã giải quyết sự cố.
4. **Quy tắc phòng ngừa (Prevention Rule)**: Quy tắc bất di bất dịch cần tuân thủ khi viết code mới hoặc sửa code để không bao giờ tái phạm.

---

## 📚 Danh mục sự cố đã ghi nhận (Error Registry)

### 🔴 LỖI 01: Client bị treo "Đang kết nối..." khi dùng Server nội bộ (Intranet / Key-less Server)

- **Ngày ghi nhận**: 2026-10-20
- **Phạm vi ảnh hưởng**: Windows Client, Mobile Client kết nối qua máy chủ nội bộ BVĐKKH (`172.16.3.28`).
- **Triệu chứng (Symptom)**:
  - Web Client (`http://172.16.3.28:21114`) kết nối và điều khiển từ xa mượt mà.
  - Native Client mới build khi bấm kết nối thì bị treo ở thông báo *"Đang kết nối..."* suốt 18 - 36 giây.
  - Log file `BVĐKKH - Remote_rCURRENT.log` ghi nhận:
    `Connection closed: Failed to secure tcp: deadline has elapsed: Please try later(0)`
    `Handshake failed: invalid public key from rendezvous server`
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Upstream RustDesk thêm cơ chế mã hóa kênh WebRTC rendezvous (`key_exchange`) với thời gian chờ 18 giây (`READ_TIMEOUT`).
  2. Server `hbbs` nội bộ của bệnh viện (`172.16.3.28`) hoạt động ở chế độ private không dùng khóa mã hóa công cộng (`key` rỗng).
  3. Hàm `get_key()` trong `src/common.rs` khi thấy `key.is_empty()` đã tự động fallback lấy `config::RS_PUB_KEY` của RustDesk công cộng.
  4. Client cố bắt tay rendezvous với server nội bộ bằng public key công cộng. Do `hbbs` nội bộ không gửi gói `KeyExchange`, `conn.next()` bị timeout 18 giây, văng lỗi `?` làm hủy kết nối WebRTC.
  5. Khi fallback sang TCP, hàm `secure_tcp` tiếp tục gọi `key_exchange` và lại bị treo thêm 18 giây nữa trước khi đứt kết nối hoàn toàn.
- **Giải pháp triệt để (Resolution)**:
  - `src/common.rs`:
    - `get_key()`: Chỉ fallback sang `RS_PUB_KEY` khi `is_public(&host)` là `true` (`rustdesk.com`). Với host nội bộ / IP riêng, giữ nguyên `""`.
    - `secure_tcp_required()`: Trả về `Ok(())` ngay lập tức nếu `key.is_empty()`.
    - `key_exchange()`: Trả về `Ok(false)` ngay nếu `key.is_empty()`. Nếu có key, giảm timeout thăm dò còn 1500ms và bọc bằng `.unwrap_or(None)` để không văng lỗi sập luồng.
  - `src/client.rs`:
    - `secure_connection()`: Nếu `key.is_empty()`, gán `rs_pk = None` (không lấy `RS_PUB_KEY`), kích hoạt cơ chế fallback nội bộ key-less an toàn của RustDesk.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **KHÔNG BAO GIỜ** gán cứng public key ngoài internet cho các IP nội bộ hoặc máy chủ private.
  - Luôn đảm bảo cơ chế fail-open / graceful fallback tức thì (0ms) cho các máy chủ nội bộ không kích hoạt tính năng trao đổi khóa.

---

### 🔴 LỖI 02: Auto Installer không ghi đè bản mới, service cũ vẫn chạy, service không tự chạy ngầm

- **Ngày ghi nhận**: 2026-10-20
- **Phạm vi ảnh hưởng**: Trình cài đặt tự động `BVDKKH-Remote-AutoInstall.exe` trên Windows 7 / Windows 10.
- **Triệu chứng (Symptom)**:
  - Chạy installer xong nhưng mở ứng dụng lên vẫn là phiên bản cũ (ví dụ 1.5.16 thay vì 1.5.17).
  - Service Windows không chạy ngầm hoặc không tự khởi động lại sau khi cài.
  - Hình nền máy tính có thể đã đổi nhưng ứng dụng cốt lõi không thay đổi.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Tiến trình `rustdesk.exe` và Windows Service cũ đang chạy ngầm, giữ file lock đối với file thực thi trong thư mục cài đặt (`Program Files`).
  2. Installer không yêu cầu quyền Administrator mức cao nhất trong manifest (`app.manifest`), dẫn đến không đủ quyền dừng service hoặc ghi đè file hệ thống.
  3. Thiếu lệnh dừng triệt để tiến trình (`taskkill /F`, `sc stop`) và không có vòng lặp chờ giải phóng file lock trước khi copy đè file mới.
  4. Thiếu lệnh cấu hình tự khởi động (`sc config ... start= auto`) và thiếu ghi Registry Run key cho khay hệ thống (tray icon).
- **Giải pháp triệt để (Resolution)**:
  - `tools/auto-installer/app.manifest`: Đặt `requestedExecutionLevel level="requireAdministrator"`.
  - `tools/auto-installer/Program.cs`:
    - Trước khi cài: Dừng service bằng `net stop "RustDesk"`, ép đóng tiến trình bằng `taskkill /F /IM rustdesk.exe`.
    - Đợi 1-2 giây để Windows giải phóng file handle.
    - Copy ghi đè binary mới.
    - Sau khi copy: Chạy `sc config "RustDesk" start= auto`, `net start "RustDesk"`, và ghi Registry `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Run` để tự chạy tray khi đăng nhập Windows.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi script hoặc installer cài đặt/cập nhật trên Windows bắt buộc phải:
    1. Yêu cầu quyền Administrator ngay từ đầu (`requireAdministrator`).
    2. Dừng triệt để service và kill sạch tiến trình cũ trước khi thao tác file.
    3. Đảm bảo file unlock hoàn toàn trước khi copy đè.
    4. Cấu hình tự khởi động cho cả Windows Service (`LocalSystem`) và Tray Application (`User Session`).

---

### 🔴 LỖI 03: Build `--locked` thất bại do không đồng bộ Submodule `hbb_common`

- **Ngày ghi nhận**: 2026-10-18
- **Phạm vi ảnh hưởng**: GitHub Actions workflow (`flutter-tag.yml`, `bridge.yml`, Windows / Mobile build).
- **Triệu chứng (Symptom)**:
  - Quy trình build CI/CD báo lỗi đỏ ở bước `cargo build` với cờ `--locked`:
    `error: the lock file /.../Cargo.lock needs to be updated but --locked was passed to prevent this`
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. RustDesk upstream cập nhật các dependencies trong `libs/hbb_common/Cargo.toml` (ví dụ `tokio-tungstenite`, `tungstenite`, `webrtc`).
  2. Submodule `libs/hbb_common` trong repo trỏ tới commit cũ hoặc fork `ngtrongha/hbb_common` chưa được cập nhật tương ứng.
  3. Khi root `Cargo.lock` được cập nhật mà submodule không khớp dependencies thì cờ `--locked` của Cargo sẽ từ chối build.
- **Giải pháp triệt để (Resolution)**:
  - Bắt buộc kiểm tra commit của submodule `libs/hbb_common` từ upstream.
  - Rebase hoặc merge upstream vào fork `ngtrongha/hbb_common`.
  - Đảm bảo giữ cấu hình BVĐKKH trong `libs/hbb_common/src/config.rs`:
    `pub const RENDEZVOUS_SERVERS: &[&str] = &["172.16.3.28"];`
  - Đẩy lên GitHub và cập nhật submodule pointer trong root repository.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mỗi lần sync code từ RustDesk upstream, **BẮT BUỘC** thực hiện đồng bộ song song `hbb_common` trước khi trigger build. Tuân thủ mục 2 trong `release-workflow.md`.

---

### 🔴 LỖI 04: Build Rust thất bại do nhầm lẫn kiểu dữ liệu của hàm `timeout()` trong `hbb_common`

- **Ngày ghi nhận**: 2026-10-20
- **Phạm vi ảnh hưởng**: CI/CD GitHub Actions (`flutter-tag.yml`, build Windows MSVC, Android, iOS).
- **Triệu chứng (Symptom)**:
  - Quy trình build `cargo build` thất bại với mã lỗi exit code 101:
    `error[E0308]: mismatched types: expected u64, found Duration`
    `match timeout(std::time::Duration::from_millis(1500), conn.next()).await`
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Trong Rust standard / Tokio, hàm `tokio::time::timeout(duration, future)` nhận tham số đầu tiên là `std::time::Duration`.
  2. Tuy nhiên, trong codebase RustDesk, file `src/common.rs` import hàm `timeout` từ `hbb_common::timeout`.
  3. Hàm `hbb_common::timeout<T>(ms: u64, future: T)` được định nghĩa trong `libs/hbb_common/src/lib.rs` nhận số mili-giây dạng `u64`, không phải `Duration`.
  4. Việc truyền `Duration::from_millis(1500)` làm sai kiểu dữ liệu dẫn đến trình biên dịch từ chối build.
- **Giải pháp triệt để (Resolution)**:
  - Sửa lại lệnh gọi: `timeout(1500, conn.next()).await.unwrap_or(None)`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Khi sử dụng hàm `timeout(...)` trong `src/common.rs` hoặc bất kỳ module nào import từ `hbb_common`, luôn truyền số nguyên mili-giây `u64` (ví dụ `1500`, `READ_TIMEOUT`, `CONNECT_TIMEOUT`). Nếu muốn dùng `Duration`, phải chỉ định rõ `tokio::time::timeout(...)`.

---

### 🔴 LỖI 05: Build Android / iOS thất bại do thiếu type annotation `Vec<Value>` khi biên dịch có điều kiện `#[cfg]`

- **Ngày ghi nhận**: 2026-10-20
- **Phạm vi ảnh hưởng**: CI/CD GitHub Actions (`flutter-tag.yml`, build Android APK, iOS IPA).
- **Triệu chứng (Symptom)**:
  - Windows và Linux build thành công, nhưng Android và iOS đồng loạt báo lỗi `exit code 101`:
    `error[E0282]: type annotations needed for Vec<T>`
    `--> src/common.rs:1748:9`
    `let mut disks_info = Vec::new();`
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Khối code thu thập ổ đĩa `sysinfo::Disks` được bọc bởi `#[cfg(not(any(target_os = "android", target_os = "ios")))]` (để tránh treo `statvfs` trên Android FUSE storage).
  2. Trên Windows và Desktop OS, lệnh `disks_info.push(json!({...}))` được biên dịch nên trình biên dịch Rust tự động suy diễn kiểu `Vec<Value>`.
  3. Trên Android và iOS, khối `push` bị bỏ qua bởi preprocessor, trong khi biến `disks_info` vẫn được truyền vào macro `json!({"disks": disks_info})`. Do `disks_info` là `Vec::new()` rỗng không có phần tử nào được push, Rust không thể suy diễn kiểu `T` của vector.
- **Giải pháp triệt để (Resolution)**:
  - Khai báo rõ ràng kiểu dữ liệu cho vector: `let mut disks_info: Vec<Value> = Vec::new();`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi biến `Vec::new()` rỗng dùng chung qua nhiều nền tảng với các nhánh `#[cfg]` khác nhau BẮT BUỘC phải khai báo tường minh kiểu dữ liệu (ví dụ `: Vec<Value>`, `: Vec<String>`) để tránh lỗi type inference khi biên dịch chéo cho mobile.

---

### 🔴 LỖI 06: Màn hình Desktop xuất hiện 2 shortcut trùng tên và 1 shortcut bị trắng (Icon gãy link) do phân mảnh User/Public Desktop

- **Ngày ghi nhận**: 2026-10-20
- **Phạm vi ảnh hưởng**: Windows 7 / 10 / 11, Auto Installer (`BVDKKH-Remote-AutoInstall.exe`), `create_shortcut.ps1`.
- **Triệu chứng (Symptom)**:
  - Trên màn hình Desktop xuất hiện 2 shortcut trùng tên `BVĐKKH - Remote`.
  - Một icon hiển thị logo bệnh viện bình thường, một icon hiển thị tờ giấy trắng (broken shortcut).
  - Tên hiển thị bị phân mảnh giữa `BVĐKKH` và `BVDKKH`, kèm lỗi typo `BVĐKKH - Remoter` trong `Cargo.toml` và một số file giao diện.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Desktop của người dùng hiển thị gộp từ cả 2 thư mục: `C:\Users\Public\Desktop` và `C:\Users\<User>\Desktop`.
  2. Các bản cài cũ từng tạo shortcut trong thư mục Desktop cá nhân của User trỏ vào đường dẫn cũ (`Program Files\RustDesk` hoặc `Program Files\BVĐKKH - Remote`). Khi bản mới cài đặt vào `Program Files\BVDKKH - Remote` và tạo shortcut trong `Public\Desktop`, shortcut cũ trong User Desktop không bị xóa, bị gãy đường dẫn TargetPath dẫn tới hiển thị icon trắng.
  3. Thiếu cơ chế dọn dẹp (`CleanOldShortcuts`) quét toàn bộ profile người dùng trước khi tạo shortcut mới.
  4. Shortcut không được gán tường minh `IconLocation = targetExe + ",0"`.
  5. Typo `Remoter` trong `ProductName` của Cargo.toml và các file cấu hình giao diện.
- **Giải pháp triệt để (Resolution)**:
  - Bổ sung hàm `CleanOldShortcuts()` trong `Program.cs` quét sạch các shortcut cũ (`BVĐKKH*`, `BVDKKH*`, `RustDesk*`) trên cả Public Desktop và User Desktop của tất cả profile.
  - Gán tường minh `shortcut.IconLocation = targetExe + ",0"` trong `CreateLnk`.
  - Gọi `SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero)` để refresh ngay lập tức icon cache của Windows Explorer.
  - Chuẩn hóa tên shortcut & giao diện là `BVĐKKH - Remote`, tên thư mục cài đặt `BVDKKH - Remote` (ASCII), sao chép đủ cả 3 file thực thi (`BVĐKKH - Remote.exe`, `BVDKKH - Remote.exe`, `rustdesk.exe`).
  - Sửa toàn bộ lỗi typo `Remoter` -> `Remote` trong `Cargo.toml`, Dart, Tis, CSS.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Luôn xóa sạch shortcut cũ ở Desktop cá nhân người dùng trước khi ghi shortcut mới vào Public Desktop để tránh trùng lặp icon.
  - Luôn gán `IconLocation` tường minh trỏ vào file `.exe` đích.

---

### 🔴 LỖI 07: Windows Defender kích hoạt cảnh báo `Behavior:Win32/DefenseEvasion.A!ml` khi cài đặt

- **Ngày ghi nhận**: 2026-10-20
- **Phạm vi ảnh hưởng**: Windows 10 / 11, Auto Installer (`BVDKKH-Remote-AutoInstall.exe`).
- **Triệu chứng (Symptom)**:
  - Khi chạy file `BVDKKH-Remote-AutoInstall.exe` trên Desktop, Windows Defender bật popup cảnh báo mức Severe:
    `Behavior:Win32/DefenseEvasion.A!ml`
    `Category: Suspicious Behavior`
    `Details: This program is dangerous and executes commands from an attacker.`
    File cài đặt bị cô lập hoặc chặn thực thi.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Trong bản cập nhật trước, hàm `ConfigureFirewallRules` gọi tiến trình con `powershell.exe -NoProfile -Command "New-NetFirewallRule ... -EdgeTraversalPolicy Allow ..."` và chuỗi lệnh `netsh advfirewall` để tự động mở cổng tường lửa.
  2. Windows Defender tích hợp Antimalware Scan Interface (AMSI) và cơ chế phân tích hành vi thời gian thực dựa trên Machine Learning (`!ml`).
  3. Khi một file thực thi mới trong thư mục cá nhân (`Desktop`, `Downloads`) kích hoạt tiến trình PowerShell ẩn để thay đổi chính sách tường lửa / NAT traversal, Defender nhận định đây là hành vi đặc trưng của mã độc lẩn tránh phòng thủ (Defense Evasion - MITRE ATT&CK TA0005) và lập tức gắn cờ.
- **Giải pháp triệt để (Resolution)**:
  - Loại bỏ hoàn toàn các lệnh gọi tiến trình ngoài `powershell.exe` và `netsh.exe`.
  - Chuyển sang sử dụng trực tiếp **Windows Firewall COM API (`HNetCfg.FwPolicy2` và `HNetCfg.FWRule`)** nội bộ trong tiến trình C#.
  - Thiết lập đầy đủ các quy tắc tường lửa (Application, Service, TCP 21115-21119, UDP 21116 EdgeTraversal, WOL) qua COM interface.
  - Vì chạy in-process trực tiếp qua API chính thức của Microsoft, không sinh ra tiến trình command-line con, AMSI không bị kích hoạt và loại trừ 100% cảnh báo `DefenseEvasion.A!ml`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **TUYỆT ĐỐI KHÔNG** gọi `powershell.exe -Command` hay các tiện ích dòng lệnh để sửa đổi cấu hình bảo mật/tường lửa từ bên trong các công cụ thực thi `.exe`. Luôn sử dụng Win32/COM API chính quy để thực hiện cấu hình in-process.

---

### 🔴 LỖI 08: Client báo "Chưa sẵn sàng" / "Máy chủ: Chưa kết nối" do thiếu TOML nội bộ và Icon trắng do lỗi quét User Profile

- **Ngày ghi nhận**: 2026-10-20
- **Phạm vi ảnh hưởng**: Windows 7 / 10 / 11, Auto Installer (`BVDKKH-Remote-AutoInstall.exe`), Script sửa lỗi nhanh (`Fix-BVDKKH-Remote.bat`).
- **Triệu chứng (Symptom)**:
  - Bản Sciter/Portable khi chạy thủ công thì hiện "Ready" (chấm xanh), nhưng bản cài đặt chính thức (Flutter) mở lên luôn báo:
    - `Máy chủ: Chưa kết nối` (chấm đỏ)
    - `Dịch vụ: Chưa sẵn sàng` (chấm đỏ)
    - `Not ready. Please check your connection`
  - Trên màn hình Desktop xuất hiện shortcut `BVDKKH - Remote` (hoặc `BVĐKKH - Remote`) với biểu tượng tờ giấy trắng (icon gãy).
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. **Thiếu file cấu hình server nội bộ (TOML)**: Dịch vụ Windows chạy dưới quyền `LocalSystem` hoặc `LocalService`. Khi không tìm thấy file `RustDesk2.toml` / `BVĐKKH - Remote2.toml` trong `System32\config\systemprofile\AppData\Roaming\...` và `ProgramData`, tiến trình background `--server` không tải được thiết lập `custom-rendezvous-server = '172.16.3.28'` và `key = ''`. Kết quả là trạng thái trực tuyến trả về `<= 0`, client Flutter đọc qua IPC nhận `status_num = -1` (Chưa sẵn sàng).
  2. **Icon trắng do lỗi quét User Profile**: Khi `CleanOldShortcuts()` duyệt `C:\Users`, lệnh `Directory.GetDirectories(@"C:\Users")` gặp junction/thư mục hạn chế quyền (như `All Users`, `Default User`) văng ngoại lệ `UnauthorizedAccessException`. Do không bọc `try/catch` từng thư mục, toàn bộ vòng lặp bị hủy sớm, khiến shortcut cũ trên Desktop cá nhân của người dùng không bị xóa.
  3. **Race condition khi unpack**: Bộ cài tự động kill tiến trình sau 1.5s trong khi gói nén 70MB chưa kịp giải nén xong trên các máy ổ cứng HDD/cấu hình yếu.
- **Giải pháp triệt để (Resolution)**:
  - Trong `Program.cs`:
    - Thêm hàm `WriteServerConfig()`: Ghi đồng loạt file cấu hình `RustDesk2.toml`, `BVĐKKH - Remote2.toml`, `BVDKKH - Remote2.toml` chứa `custom-rendezvous-server = '172.16.3.28'`, `relay-server = '172.16.3.28'`, `key = ''`, `api-server = 'http://172.16.3.28:21114'` vào: `ProgramData`, `systemprofile`, `SysWOW64\systemprofile`, `LocalService`, User `APPDATA`, và tất cả user profiles trong `C:\Users`.
    - Chờ unpack tối đa 10s (`File.Exists`) trước khi dừng tiến trình.
    - Duyệt an toàn từng thư mục người dùng với `try/catch` độc lập và quét thêm cả `OneDrive\Desktop`.
    - Tạo song song shortcut tại cả `CommonDesktopDirectory` và `Desktop` cá nhân với `IconLocation = mainExe + ",0"`.
  - Tạo công cụ sửa chữa tức thì `Fix-BVDKKH-Remote.bat` cho IT chạy 1-click tại máy trạm.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Khi triển khai môi trường máy chủ nội bộ, **BẮT BUỘC PHẢI GHI FILE CẤU HÌNH SERVER NỘI BỘ (TOML)** vào cả phạm vi System Service (`systemprofile`, `ProgramData`) và User GUI (`APPDATA`) trước khi kích hoạt dịch vụ.
  - Vòng lặp quét profile người dùng trên Windows bắt buộc phải dùng per-directory `try/catch` để tránh bị dừng sớm bởi các junction link.

---

### 🔴 LỖI 09: Xuất hiện 2 thư mục trùng lặp trong Program Files (BVDKKH và BVĐKKH) và 2 file .exe trong thư mục cài đặt

- **Ngày ghi nhận**: 2026-10-20
- **Phạm vi ảnh hưởng**: Windows 7 / 10 / 11, Auto Installer (`BVDKKH-Remote-AutoInstall.exe`), Script cài đặt (`cai_dat.bat`, `install_official.ps1`), Script sửa lỗi (`Fix-BVDKKH-Remote.bat`).
- **Triệu chứng (Symptom)**:
  - Trong `C:\Program Files` (hoặc `Program Files (x86)`) xuất hiện song song 2 thư mục: `BVDKKH - Remote` (không dấu ASCII) và `BVĐKKH - Remote` (có dấu Unicode).
  - Bên trong thư mục cài đặt xuất hiện đồng thời cả 2 tệp thực thi trùng lặp: `BVDKKH - Remote.exe` và `BVĐKKH - Remote.exe` (kèm `rustdesk.exe`).
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Mã nguồn RustDesk cốt lõi (`src/common.rs`) định nghĩa `crate::get_app_name()` trả về `"BVĐKKH - Remote"`. Do đó tiến trình background và installer nội bộ của RustDesk trỏ tới `C:\Program Files\BVĐKKH - Remote`.
  2. Trong Auto Installer `Program.cs` và `cai_dat.bat`, biến `targetDir` trước đây lại được gán là `Path.Combine(pf, "BVDKKH - Remote")` (không dấu ASCII).
  3. Để "phòng ngừa gãy đường dẫn", các đoạn mã copy tệp đã sao chép `sourceExe` thành cả `BVĐKKH - Remote.exe` và `BVDKKH - Remote.exe`, đồng thời copy chéo sang cả thư mục `BVĐKKH - Remote`.
  4. Hậu quả là trên máy người dùng tồn tại đồng thời cả 2 thư mục trong `Program Files` và 2 file thực thi trùng lặp.
- **Giải pháp triệt để (Resolution)**:
  - Chuẩn hóa duy nhất 1 thư mục cài đặt chính thức: `C:\Program Files\BVĐKKH - Remote` (Unicode khớp với RustDesk core).
  - Chuẩn hóa duy nhất 1 tệp thực thi thương hiệu chính thức: `BVĐKKH - Remote.exe` (và `rustdesk.exe` cho cơ chế kỹ thuật nội bộ).
  - Trong `Program.cs`:
    - Thêm hàm `MigrateAndCleanLegacyDirectories()`: Di chuyển các file cấu hình từ thư mục cũ `BVDKKH - Remote` sang `BVĐKKH - Remote`, sau đó xóa sạch thư mục cũ `BVDKKH - Remote`.
    - Xóa tệp trùng lặp `BVDKKH - Remote.exe` nếu tồn tại trong `targetDir`.
    - Dọn dẹp subkey Registry Uninstall cũ `SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\BVDKKH - Remote` và Run key cũ.
  - Đồng bộ cập nhật cơ chế xóa thư mục và tệp trùng lặp này vào `Fix-BVDKKH-Remote.bat`, `cai_dat.bat` và `install_official.ps1`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **TUYỆT ĐỐI KHÔNG** sao chép song song 2 file thực thi hay duy trì 2 thư mục mang cùng thương hiệu ở dạng có dấu và không dấu (ASCII và Unicode). Luôn chọn duy nhất một tên chuẩn đồng bộ với `crate::get_app_name()` (`BVĐKKH - Remote`). Mọi bản cũ khác tên phải được tự động chuyển dữ liệu (migrate) và xóa sạch thư mục cũ.

---


---

### 🔴 LỖI 10: Auto Installer báo lỗi "The specified executable is not a valid application for this OS platform" do lệch kiến trúc OS 32-bit hoặc tệp tải về bị hỏng/chặn bởi tường lửa

- **Ngày ghi nhận**: 2026-10-21
- **Phạm vi ảnh hưởng**: Windows 7 / 8 / 10 / 11 (x86 và x64), Auto Installer (`BVDKKH-Remote-AutoInstall.exe`).
- **Triệu chứng (Symptom)**:
  - Khi chạy cài đặt tự động, thanh tiến trình dừng lại ở khoảng 85% và báo lỗi đỏ:
    `✕ Quá trình cài đặt gián đoạn`
    `Lỗi: The specified executable is not a valid application for this OS platform.`
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. **Lệch kiến trúc Hệ điều hành (OS) và Phần cứng (CPU)**: Hàm `GetNativeSystemInfo` nhận diện kiến trúc CPU vật lý (chip Intel/AMD 64-bit trả về `PROCESSOR_ARCHITECTURE_AMD64`). Tuy nhiên, nhiều máy trạm bệnh viện cài đặt bản Windows 10 32-bit (x86) để tương thích máy móc/phần mềm cũ. Trình cài đặt nhận định nhầm hệ điều hành là 64-bit nên tải gói `rustdesk-1.5.17-x86_64.exe`. Khi `Process.Start` gọi file thực thi 64-bit trên Windows 32-bit, Windows trả về lỗi Win32 mã 193 (`ERROR_BAD_EXE_FORMAT` -> .NET dịch thành `The specified executable is not a valid application for this OS platform`).
  2. **Tập tin tải về bị hỏng hoặc tường lửa mạng chặn tải .exe**: Mạng bệnh viện (Fortinet/Sophos/proxy) hoặc Antivirus chặn tải file `.exe` từ GitHub Releases, khiến file lưu trong `%TEMP%` là trang HTML báo lỗi mạng hoặc file 0 KB. Khi thực thi, Windows cũng trả về lỗi mã 193.
  3. **Thiếu cơ chế ưu tiên gói cục bộ**: Bản cũ không kiểm tra thư mục hiện hành hoặc thư mục `src\` có sẵn gói offline mà chuyển thẳng ra mạng.
- **Giải pháp triệt để (Resolution)**:
  - Trong `tools/auto-installer/Program.cs`:
    - `DetectEnvironment()`: Bổ sung ràng buộc `if (!Environment.Is64BitOperatingSystem) info.Arch = "x86";`. Dù CPU là gì, nếu Windows là 32-bit thì bắt buộc chỉ định `Arch = "x86"`.
    - Thêm hàm `IsValidExecutable(filePath, out errorMessage)`: Kiểm tra file tồn tại, dung lượng >= 2MB (loại trừ file rỗng và trang lỗi HTML), và đọc 2 byte đầu tiên phải là chữ ký Windows PE `MZ` (`0x4D`, `0x5A`).
    - Thêm hàm `ResolveLocalInstallerFile()`: Ưu tiên tìm kiếm các gói cài đặt có sẵn trong thư mục của Auto-Installer và thư mục con `src\` trước khi kết nối mạng LAN hoặc Internet.
    - Cập nhật `ResolveMatchingAsset()`: Với `info.Arch == "x86"`, chỉ chọn gói `x86-sciter` và fallback về `rustdesk-{ver}-x86-sciter.exe`.
    - Kiểm tra `IsValidExecutable()` trước khi thực thi tại GUI, Silent và `PerformCompleteInstall()`.
    - Cập nhật `build.bat` đồng bộ sao chép sang cả `CaiDat\BVDKKH-Remote-AutoInstall.exe`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Luôn kiểm tra `Environment.Is64BitOperatingSystem` để xác định chính xác năng lực thực thi nhị phân của OS, không dựa thuần túy vào thông số CPU từ `GetNativeSystemInfo`.
  - Luôn kiểm tra tính toàn vẹn nhị phân (kích thước tối thiểu và header `MZ`) của mọi file tải về hoặc giải nén trước khi gọi `Process.Start`.

---

### 🔴 LỖI 11: RustDesk chạy nền nhưng Server báo Offline, mở GUI mới Online (do Service Key Unicode, Session Bouncing & Handle Leak, thiếu Fallback an toàn trong Tray & thiếu Auto-Enrollment)

- **Ngày ghi nhận**: 2026-10-21
- **Phạm vi ảnh hưởng**: Windows Client (`rustdesk`), Auto Installer (`Program.cs`), `Fix-BVDKKH-Remote.bat`, `cai_dat.bat`, và API Server (`rustdesk-api-server-pro`).
- **Triệu chứng (Symptom)**:
  - RustDesk đã khởi động chạy nền (qua Windows Service hoặc System Tray autostart khi đăng nhập Windows), nhưng trên web quản trị máy chủ thiết bị luôn báo Offline.
  - Khi người dùng nhấp đúp mở giao diện RustDesk GUI thì thiết bị mới chuyển sang Online (chấm xanh). Đóng GUI lại thì sau một thời gian bị Offline.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. **Tên Service chứa ký tự Unicode (`BVĐKKH - Remote`)**: Tiện ích `sc.exe` trên Windows không hỗ trợ ký tự Unicode trong Service Key, khiến lệnh `sc create` / `sc start` thất bại hoặc không thể điều khiển service.
  2. **Vòng lặp Session Bouncing, bỏ sót liveness check & kẹt Handle Process**:
     - Trong `run_service()` của `src/platform/windows.rs`, khi máy tính ở màn hình khóa hoặc chưa có user đăng nhập, `get_current_session()` trả về `0xFFFFFFFF` (`u32::MAX`). Do không kiểm tra giá trị này, code gán `session_id = u32::MAX` và gọi `launch_server()` thất bại liên tục.
     - Kiểm tra đổi session ở đầu vòng lặp `loop` (`if !sids.contains(...) || !is_share_rdp()`) luôn chạy mỗi vòng lặp (vì `!is_share_rdp()` mặc định là true) nhưng lại thiếu debounce, làm vô hiệu hóa bộ đệm thời gian ở nhánh timeout và gây kill-loop liên tục.
     - Lệnh `if tmp == u32::MAX { continue; }` ở nhánh timeout đã bỏ qua hoàn toàn việc kiểm tra tiến trình `h_process` còn sống hay không, khiến server không thể khởi động lại khi màn hình bị khóa hoặc chưa có session console.
     - Khi `CloseHandle(h_process)` được gọi nếu tiến trình server kết thúc, biến `h_process` không được gán lại thành `NULL`. Do đó ở các vòng lặp sau, `h_process.is_null()` trả về `false` và `GetExitCodeProcess` thất bại với mã lỗi invalid handle, khiến service bị kẹt vĩnh viễn không bao giờ khởi động lại server.
  3. **Thiếu cơ chế Server Fallback trong `--tray` & Race Condition gây sập Tray**:
     - Khi người dùng đăng nhập Windows, Registry Run key khởi chạy `rustdesk.exe --tray`. Trước đây `--tray` chỉ tạo icon khay hệ thống mà không khởi động server ngầm nếu Windows Service không chạy, khiến thiết bị Offline hoàn toàn cho tới khi bấm mở GUI.
     - Khi bổ sung fallback, nếu gọi trực tiếp `start_server(true, false)` (ép `is_server = true`) mà pipe IPC đang bị chiếm dụng bởi tiến trình khác, hàm sẽ gọi `std::process::exit(-1)` làm sập và mất icon khay hệ thống của người dùng.
  4. **API Server từ chối kết nối từ Agent mới hoặc thiết bị Ghost/Clone**: Tại `agentws/agent_hub.go` và `controller/api/agent.go`, hàm xác thực `VerifyAgentCredentials` trả về `false` (401 Unauthorized) nếu thiết bị chưa được tạo thủ công trước trong CSDL `model.Device`, hoặc khi thiết bị đổi UUID do nhân bản/ghost Windows dù đã cung cấp master token hợp lệ.
- **Giải pháp triệt để (Resolution)**:
  1. **Chuẩn hóa Service Key ASCII**: Đổi service name từ `"BVĐKKH - Remote"` thành `"BVDKKH-Remote"`, giữ nguyên DisplayName `"BVĐKKH - Remote Service"`. Cập nhật trong `Program.cs`, `windows.rs`, `Fix-BVDKKH-Remote.bat`, và `cai_dat.bat`. Bổ sung fallback kiểm tra cả `"BVDKKH - Remote"` (có dấu cách) trong `start_os_service()` và `run_service()`. Thêm lệnh dừng service trong `get_install_service_commands()`.
  2. **Khắc phục Session Bouncing, Handle Process & Liveness Check**:
     - Trong `windows.rs`: Kiểm tra chặn `u32::MAX`, mặc định fallback về session 0.
     - Áp dụng đồng bộ debounce cooldown 2000ms cho session change và 1500ms cho `launch_server()` ở cả đầu vòng lặp và nhánh timeout, đồng thời cập nhật `last_session_change` và `last_launch_attempt`.
     - Loại bỏ lệnh `continue;` khi `tmp == u32::MAX` để đảm bảo logic kiểm tra tiến trình sống (`process_dead`) luôn được thực thi.
     - Khi tiến trình server kết thúc và handle được đóng bằng `CloseHandle(h_process)`, lập tức gán `h_process = NULL;` để đảm bảo chu kỳ sau nhận diện chính xác và khởi chạy lại server.
  3. **Multi-tier Server Fallback an toàn chống Crash trong `--tray`**: Trong `tray.rs`, kiểm tra `if !crate::platform::is_self_service_running()`, gọi `crate::server::start_server(false, false)`. Hàm này sẽ thăm dò kết nối IPC trước; nếu server đã có sẵn thì tái sử dụng kết nối an toàn, nếu chưa có thì tự động khởi động server ngầm 24/7 mà không bao giờ kích hoạt `exit(-1)`.
  4. **Tự động ghi danh (Auto-Enrollment & Rebinding)**: Trong `agentws/agent_hub.go` và `api/agent.go`, tự động insert `model.Device` mới hoặc gán `Uuid` nếu trống khi Agent kết nối. Nếu máy bị ghost/thay đổi UUID nhưng gửi kèm `DEPLOYMENT_AGENT_TOKEN` hợp lệ, cho phép cập nhật lại UUID mới và đánh dấu `is_online = true`, `os`, `version`, `hostname`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Tên định danh Windows Service (Service Key) **BẮT BUỘC PHẢI LÀ ASCII THUẦN** (`BVDKKH-Remote`). Chỉ sử dụng tiếng Việt có dấu trong thuộc tính `DisplayName`.
  - Mọi thao tác xử lý Session ID trên Windows **BẮT BUỘC PHẢI LOẠI TRỪ** `0xFFFFFFFF` (`u32::MAX`) và phải có debounce/cooldown ở mọi điểm kiểm tra session change.
  - Sau khi gọi `CloseHandle(h_process)`, **BẮT BUỘC PHẢI GÁN** `h_process = NULL;` để tránh lỗi dangling/invalid handle làm kẹt vòng lặp giám sát.
  - Tuyệt đối không gọi `continue;` bỏ qua khối giám sát tiến trình con trong các vòng lặp service quản lý process.
  - Khi khởi động server dự phòng từ tiến trình không đặc quyền (tray/user mode), luôn sử dụng hàm thăm dò IPC (`start_server(false, false)`) thay vì ép `is_server = true` để tránh race condition gây crash tiến trình.

---

### 🔴 LỖI 12: Màn hình WebAdmin bị xám toàn bộ (Grey Screen) sau khi đóng dialog Thêm hoặc Sửa Nhóm thiết bị

- **Ngày ghi nhận**: 2026-10-22
- **Phạm vi ảnh hưởng**: WebAdmin Flutter (`rustdesk_admin`), `DeviceGroupsPage`.
- **Triệu chứng (Symptom)**:
  - Khi người dùng ở trang "Nhóm thiết bị" (`/device-groups`), bấm "Thêm nhóm mới" hoặc "Đổi tên nhóm", sau đó bấm "Hủy" hoặc "Tạo nhóm/Lưu thay đổi", dialog đóng lại nhưng toàn bộ màn hình WebAdmin chuyển sang màu xám đặc (Grey Screen of Death), không còn hiển thị nội dung hay thanh menu.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Trong ứng dụng Flutter sử dụng GoRouter với cấu trúc `ShellRoute`, `context` của `DeviceGroupsPage` gắn liền với Navigator lồng bên trong (`_shellNavigatorKey`).
  2. Khi gọi `showDialog()`, Flutter đẩy route của Dialog lên Root Navigator (`_rootNavigatorKey`).
  3. Bên trong dialog builder, code sử dụng `Navigator.of(context).pop()` (sử dụng `context` của trang cha truyền vào qua closure) thay vì `Navigator.of(ctx).pop()` (dùng `ctx` là `BuildContext` riêng của Dialog).
  4. Lệnh này đã pop nhầm `DeviceGroupsPage` ra khỏi `ShellRoute`, để lại một shell route rỗng không có nội dung, khiến Flutter Web hiển thị màn hình xám xịt.
  5. Đồng thời, sau các thao tác bất đồng bộ `createGroup()` / `editGroup()`, thiếu kiểm tra an toàn `if (mounted)` trước khi gọi `_loadGroups()` và `setState()`.
- **Giải pháp triệt để (Resolution)**:
  - Trong `DeviceGroupsPage`:
    - Thay thế toàn bộ `Navigator.of(context).pop()` trong các nút Hủy, Tạo nhóm, Lưu thay đổi bằng `Navigator.of(ctx).pop()`.
    - Bổ sung `if (mounted)` an toàn trước khi gọi `_loadGroups()` sau các tác vụ async.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Trong bất kỳ Dialog, ModalBottomSheet hay Popup nào, **BẮT BUỘC PHẢI DÙNG `BuildContext` CỦA CHÍNH BUILDER ĐÓ** (ví dụ `Navigator.of(ctx).pop()`) để đóng popup, **TUYỆT ĐỐI KHÔNG** dùng `context` của widget cha nằm ngoài dialog trong các kiến trúc `ShellRoute` / nested navigator.

---

### 🔴 LỖI 13: Chuẩn hóa toàn diện định danh không dấu "BVDKKH-Remote", biên dịch trực tiếp ra BVDKKH-Remote.exe và xử lý hiện tượng chồng chữ (Ghosting) khi cập nhật hình nền máy trạm

- **Ngày ghi nhận**: 2026-10-22
- **Phạm vi ảnh hưởng**: Toàn hệ thống (Cargo, CMake, Auto-Installer, Service, Scripts, WebAdmin).
- **Triệu chứng (Symptom)**:
  - Binary sau khi build vẫn mang tên `rustdesk.exe`, các script cài đặt phải copy/rename dẫn tới trùng lặp và phân mảnh.
  - Tên tiếng Việt có dấu (`BVĐKKH`) và khoảng trắng (` `) gây lỗi đường dẫn, lỗi service Windows và registry encoding.
  - Hình nền chỉ được tạo một lần lúc cài đặt. Khi người dùng hoặc IT đổi tên máy tính trong quá trình sử dụng, hình nền không được cập nhật; hoặc khi vẽ lại hình nền mới, chữ mới bị đè lên chữ cũ gây lem mực, bóng mờ (text ghosting).
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. `Cargo.toml` không cấu hình `[[bin]] name = "BVDKKH-Remote"` và `default-run = "BVDKKH-Remote"`, khiến `cargo build` sinh ra `rustdesk.exe`.
  2. Đường dẫn có dấu và dấu cách (`BVĐKKH - Remote`) gây khó khăn cho CLI command, PowerShell script và các registry key.
  3. Cơ chế vẽ hình nền GDI+ trong PowerShell vẽ chữ trực tiếp bằng `DrawString` mà không xóa vùng chữ cũ trước, dẫn đến việc chữ mới vẽ đè lên nét chữ cũ.
  4. Chưa có cơ chế hook tự động cập nhật hình nền khi khởi động dịch vụ và chưa có API đồng bộ hình nền/tọa độ từ WebAdmin.
- **Giải pháp triệt để (Resolution)**:
  - **Chuẩn hóa Binary & Cargo**:
    - `rustdesk/Cargo.toml`: Thiết lập `[[bin]] name = "BVDKKH-Remote"` và `default-run = "BVDKKH-Remote"`.
    - `rustdesk/flutter/windows/CMakeLists.txt` & `Runner.rc`: Chuẩn hóa `BINARY_NAME` và Assembly Metadata sang `BVDKKH-Remote`.
    - Chuẩn hóa thư mục cài đặt `C:\Program Files\BVDKKH-Remote`, chứa duy nhất file `BVDKKH-Remote.exe`.
    - Chuẩn hóa Windows Service `BVDKKH-Remote` và Desktop Shortcut `BVDKKH-Remote.lnk`.
  - **Tự động cập nhật hình nền & Chống Ghosting**:
    - Bổ sung lệnh xóa nền `$g.FillRectangle([System.Drawing.Brushes]::White, ...)` trước khi gọi `$g.DrawString(...)`.
    - Gọi `setup_hospital_wallpaper_native()` trong `run_service()` của `src/platform/windows.rs` để tự động kiểm tra và vẽ lại hình nền khi khởi động dịch vụ hoặc máy trạm.
    - Xây dựng API WebAdmin (`/api/wallpaper`, `/admin/settings/wallpaper`) và công cụ kéo thả tọa độ trực quan trên Flutter WebAdmin để tùy biến vị trí và phôi ảnh từ xa.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi dự án xây dựng sản phẩm tùy biến (custom branded build) bắt buộc phải cấu hình `[[bin]]` trong `Cargo.toml` để trình biên dịch sinh trực tiếp binary đúng tên, không phụ thuộc vào script copy/rename sau build.
  - Khi vẽ lại văn bản động lên ảnh bằng thư viện đồ họa (GDI+/Skia), luôn luôn phải dọn sạch (clear/fill) bounding box cũ trước khi render nét vẽ mới để triệt tiêu text ghosting.

## 🔄 Quy trình tự động cập nhật khi gặp lỗi mới

Khi gặp bất kỳ lỗi mới nào trong quá trình phát triển:
1. **Sau khi tìm ra nguyên nhân & cách sửa**: Thêm một mục `### 🔴 LỖI [XX]` mới vào cuối file này.
2. **Cập nhật bộ nhớ**: Thêm tóm tắt vào `.agents/memory/error-patterns.md`.
3. **Commit kèm thay đổi**: Đưa việc ghi chép này vào cùng commit sửa lỗi để lưu vết lịch sử trong Git.



---

### 🔴 LỖI: Khung xám lỗi Render trên Mobile Release (`Obx` không đọc `Rx` biến) và viền trắng đáy `RemotePage` ở Light Mode

- **Ngày ghi nhận**: 2026-11-24
- **Phạm vi ảnh hưởng**: Flutter Mobile Client (Android/iOS Release APK/IPA), `PeerTabPage`, `RemotePage`, `ViewCameraPage`.
- **Triệu chứng (Symptom)**:
  1. Thanh chuyển tab (`Gần đây`, `Yêu thích`, `Mạng LAN`, `Danh bạ`, `Nhóm`) trên Mobile hiển thị thành **một khối chữ nhật màu xám đặc** (`ErrorWidget` của Flutter ở bản release) thay vì các nút pill.
  2. Màn hình điều khiển từ xa (`RemotePage`) khi máy ở chế độ Light Mode xuất hiện **dải nền trắng** dưới chân thanh `Floating Pill Dock`.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Trong `PeerTabPage._createSwitchBar()`, widget item được bọc trong `Obx(() => ...)` chỉ để đọc `hover.value` (biến `RxBool`). Khi thêm nhánh `isMobile ? mobilePillDeco : (hover.value ? ...)` trên Mobile, nhánh `hover.value` không bao giờ được thực thi trong quá trình build. GetX `Obx` không phát hiện bất kỳ `Rx` nào được đọc nên ném ngoại lệ **`Improper use of a GetX has been detected`**, khiến toàn bộ thanh tab bị thay bằng khung xám `ErrorWidget` ở bản release.
  2. Trong `RemotePage` và `ViewCameraPage`, `Scaffold` không set `backgroundColor: MyTheme.canvasColor`. Khi thay `BottomAppBar` đặc bằng `Floating Pill Dock` có padding/margin xung quanh, nền `scaffoldBackgroundColor` sáng (Light Mode) bị lộ ra phía dưới thanh dock.
- **Giải pháp triệt để (Resolution)**:
  - `flutter/lib/common/widgets/peer_tab_page.dart`: Tách nhánh `isMobile` ra ngoài `Obx(...)` — Mobile dùng trực tiếp `Tooltip -> InkWell -> Container` (không cần `hover.value`), chỉ Desktop mới bọc `Obx` cho trạng thái hover chuột.
  - `flutter/lib/mobile/pages/remote_page.dart` và `view_camera_page.dart`: Đặt tường minh `backgroundColor: MyTheme.canvasColor` cho `Scaffold`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **TUYỆT ĐỐI KHÔNG** để nhánh điều kiện (`if (isMobile)`) bên trong `Obx(() => ...)` bỏ qua hoàn toàn việc đọc biến `.value` của `Rx`. Nếu nhánh nào không đọc biến reactive, phải tách `Obx` chỉ bọc đúng nhánh/widget thực sự đọc `.value`.
  - Mọi màn hình toàn màn hình nền tối có Floating Dock (`RemotePage`, `ViewCameraPage`) bắt buộc đặt `Scaffold(backgroundColor: MyTheme.canvasColor)` để không bị lộ nền Light Theme dưới các khoảng trống/SafeArea.

---

### 🔴 LỖI 14: Kết nối LAN bệnh viện chậm đầu phiên (3–17s), dễ kẹt Relay / timeout `LAN WebRTC/UDP`, `nat_type = 2` bị kẹt và ngập socket `TIME_WAIT`

- **Ngày ghi nhận**: 2026-12-01
- **Phạm vi ảnh hưởng**: Windows Client (`rustdesk`, `libs/hbb_common`) và Docker `rustdesk-hbbr` (`172.16.3.28`) trên mạng LAN liên VLAN bệnh viện (`10.0.2.x` ↔ `10.0.1.x` ↔ `172.16.3.28`).
- **Triệu chứng (Symptom)**:
  - Kết nối trong mạng LAN nội bộ (`< 1ms`, 0% packet loss) mất **3–17 giây** mới vào phiên, có lúc rơi vào **Relay** qua `172.16.3.28:21117` (mở trùng 2 cặp relay liên tiếp cách nhau ~1.5s) hoặc giật lag kéo dài.
  - Log client ghi nhận:
    - `KeyExchange` chờ hết timeout `1500ms` (do OSS `hbbs 1.1.16` không có `KeyExchange` server-first) + giữ relay `2.5s` chờ WebRTC offerer tiền xác thực.
    - `UDP NAT test` tới `172.16.3.28:21116` timeout (`400ms–3s`) + 4 lỗi `failed to resolve stun host` / IPv6 timeout.
    - Nâng cấp `LAN WebRTC/UDP` sau đăng nhập mất ~`1020ms` (sát ngưỡng timeout `1300ms` phía client và `2000ms` phía máy bị điều khiển) vì ICE gom cả địa chỉ card ảo Hyper-V (`vEthernet (Default Switch) 172.25.192.1`).
    - Cả cấu hình Service và User trên máy trạm bị kẹt `nat_type = 2 (SYMMETRIC)` dù kiểm tra thực tế TCP `TestNatRequest` tới `21116` & `21115` trả về cùng cổng (`ASYMMETRIC = 1`, không có SNAT).
    - `netstat` ghi nhận ~`78` socket `TIME_WAIT` tới `172.16.3.28:21114` khi chạy nền do cầu nối `http_request_sync` tạo mới runtime Tokio và `reqwest::Client` mỗi lần gọi.
    - Trên máy trạm RAM trống thấp (`0.8 GB / 7.5 GB`), `libs/scrap/src/common/codec.rs` giới hạn `codec thread: 1` (`available memory: 0G`).
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. **OSS `hbbs 1.1.16` không hỗ trợ các probe Pro**: `hbbs` bản OSS ký `signed_id_pk` bằng `id_ed25519` (nên **phải giữ nguyên `key` trên client** để xác thực E2E), nhưng không hỗ trợ rendezvous `KeyExchange`, không hỗ trợ UDP `TestNatRequest` và LAN nội bộ không có IPv6 STUN. Việc client vẫn chạy đủ probe IPv6, UDP NAT, pre-auth WebRTC offerer trên LAN nội bộ tạo độ trễ cộng dồn 3–5s và sinh cặp Relay trùng lặp trên `hbbr`.
  2. **Card mạng ảo Hyper-V (`172.25.192.1`) trên Windows**: `webrtc-util` trên Windows trả `iface.name()` là **Adapter GUID** (`{...}`), không phải friendly name (`"vEthernet (Default Switch)"`), nên chỉ lọc theo tên card là chưa đủ trên Windows — cần ghim `set_ip_filter` đúng IP cục bộ đang dùng kết nối LAN (`peer.local_addr().ip()`).
  3. **Timeout nâng cấp `LAN WebRTC/UDP` chặt và lệch 2 đầu**: Client chờ `1300ms` còn server (`try_lan_webrtc`) chốt `2000ms`, không đủ biên độ khi máy trạm tải cao.
  4. **Stale `nat_type = 2`**: Khi client từng fallback ra public WSS (`use_ws() == true`), `nat_type` bị ghi thành `2 (SYMMETRIC)`. Khi `remote_endpoint::select_server()` tự chuyển lại về LAN nội bộ, không kích hoạt `test_nat_type()`, khiến client kẹt ở `nat_type = 2` vĩnh viễn.
  5. **Ngập `TIME_WAIT` ở tầng Rust HTTP bridge**: `http_request_sync` và `post_request_sync` dùng `#[tokio::main(flavor = "current_thread")]` tạo mới runtime + `reqwest::Client` cho từng request từ Flutter (`support_ticket_listener` -> `utils/http_service.dart`), không tái sử dụng kết nối HTTP/1.1 Keep-Alive.
  6. **Cấu hình mặc định `hbbr` trong Docker**: Không thiết lập `SINGLE_BANDWIDTH`/`LIMIT_SPEED`/`TOTAL_BANDWIDTH`/`DOWNGRADE_START_CHECK` cho hạ tầng LAN nội bộ.
- **Giải pháp triệt để (Resolution)**:
  - **Server Docker (`172.16.3.28`)**: Giữ nguyên `rustdesk_isolated_network` (tránh gãy web-client `/ws/id`, `/ws/relay`) và giữ nguyên cặp khóa `id_ed25519`; cấu hình `hbbr` với `SINGLE_BANDWIDTH=256`, `LIMIT_SPEED=128`, `TOTAL_BANDWIDTH=2048`, `DOWNGRADE_START_CHECK=86400` (có backup `docker-compose.yml`).
  - **`rustdesk/libs/hbb_common/src/webrtc.rs`**:
    - Thêm `WebRTCStream::new_lan_for(remote_endpoint, preferred_local_ip, ms_timeout)` ghim `set_ip_filter` vào `preferred_local_ip` (đã chuẩn hóa IPv4-mapped IPv6 `::ffff:x.x.x.x`), loại bỏ hoàn toàn `172.25.192.1` trên Windows.
    - Thêm `set_interface_filter` lọc card ảo trên Unix/friendly names và lọc `!v4.is_link_local()` (`169.254/16`) cho nhánh non-LAN.
    - Thêm `selected_candidate_pair()` để log cặp ICE thực tế.
  - **`rustdesk/src/client/io_loop.rs` & `rustdesk/src/server/connection.rs`**:
    - Truyền `Some(peer.local_addr().ip())` / `Some(self.stream.local_addr().ip())` vào `WebRTCStream::new_lan_for`.
    - Đồng bộ nâng timeout nâng cấp 2 đầu: offer `850ms -> 1200ms`, client wait `1300ms -> 2500ms`, server deadline `2000ms -> 3200ms`, kèm log nguyên nhân timeout và cặp ICE đã chọn.
  - **`rustdesk/src/remote_endpoint.rs`, `rustdesk/src/common.rs`, `rustdesk/src/client.rs`**:
    - Thêm `remote_endpoint::is_internal_host()`, gọi lại `crate::test_nat_type()` khi `select_server()` chuyển tuyến; cho phép thử lại tối đa 3 lần nếu `nat_type` bị kẹt `SYMMETRIC` trên LAN nội bộ và bỏ qua `test_ipv6_sync()`.
    - Trên tuyến LAN nội bộ native (`!use_ws() && is_internal_host`), bỏ qua các probe OSS không hỗ trợ (`test_ipv6`, `test_udp_uat`, `get_ipv6_socket`, pre-auth `WebRTCStream::new`), vẫn giữ nguyên `key` xác thực E2E và nâng cấp `LAN WebRTC/UDP` sau đăng nhập.
  - **`rustdesk/src/common.rs` (HTTP Bridge Pooling)**:
    - Chuyển `http_request_sync` và `post_request_sync` sang dùng chung `HTTP_BRIDGE_RT` (Tokio multi-thread 2 worker) và pool `HTTP_BRIDGE_CLIENTS` (key theo `(TlsType, danger_accept_invalid_cert, proxy)`), chỉ dùng pool bên trong `HTTP_BRIDGE_RT` để tránh lỗi cross-runtime hyper pool.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **KHÔNG BAO GIỜ** xóa/đặt rỗng `key` trong `OVERWRITE_SETTINGS` chỉ để né timeout `KeyExchange` trên OSS `hbbs` — phải giữ nguyên xác thực `signed_id_pk` và bỏ qua đúng các probe không tồn tại trên OSS `hbbs`.
  - **KHÔNG** chuyển `hbbs`/`hbbr` sang `network_mode: host` nếu Nginx/web-client phụ thuộc Docker bridge DNS (`rustdesk_isolated_network`) và bridge đã chuyển tiếp đúng IP LAN thật.
  - Khi lọc card mạng ảo ICE trên Windows (`webrtc-util`), **KHÔNG** chỉ dựa vào `set_interface_filter` theo tên (vì Windows trả về GUID) — phải ghim theo `preferred_local_ip` qua `set_ip_filter`.
  - Mọi `reqwest::Client` được cache/pool bắt buộc chỉ được chạy trên **cùng một Tokio Runtime cố định** (`HTTP_BRIDGE_RT`), không chia sẻ pool qua nhiều runtime độc lập.
  - Không tự ý thay đổi cấu hình video của người dùng (`custom-fps`, `custom_image_quality`) khi tối ưu mạng.

---

### 🔴 LỖI 15: Kết nối ngoài LAN qua Cloudflare WSS bị lag Nagle, mất WebRTC P2P do `secure_tcp_required()` và rớt ngầm khi màn hình tĩnh (Zero New Ports)

- **Ngày ghi nhận**: 2026-12-02
- **Phạm vi ảnh hưởng**: Client kết nối ngoài LAN (`danhba.bvkhanhhoa.cloud` qua Cloudflare Proxy/Tunnel → Nginx → `hbbs`/`hbbr`), `libs/hbb_common` (`websocket.rs`, `webrtc.rs`), `libs/base` (`message.proto`), và `src/` (`client.rs`, `rendezvous_mediator.rs`, `client/io_loop.rs`, `server/connection.rs`, `server/video_qos.rs`, `api_endpoint.rs`, `remote_endpoint.rs`).
- **Triệu chứng (Symptom)**:
  - Khi ở mạng ngoài (4G/Wi-Fi nhà), kết nối chậm đầu phiên, thao tác chuột/phím trễ dù băng thông còn dư, dễ bị ngắt kết nối khi để màn hình tĩnh hoặc đổi mạng và không tự kết nối lại (`Reset by the peer`), và 100% lưu lượng kẹt qua Cloudflare WSS (`~209ms` vòng Hong Kong `CF-RAY: ...-HKG`) ngay cả khi 2 đầu có thể đi UDP P2P trực tiếp.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. **WebRTC tiền xác thực bị OSS `hbbs 1.1.16` xóa bỏ**: `create_relay()` trong `rendezvous_mediator.rs` gọi `secure_tcp_required()` trước khi gửi `webrtc_sdp_answer`; OSS `hbbs` không có `KeyExchange` nên timeout 1.5s rồi xóa trắng answer, làm mất 1.5s–2.5s và hủy 100% khả năng lên P2P UDP.
  2. **Nagle bật trên WebSocket**: `libs/hbb_common/src/websocket.rs` đặt `disable_nagle = false` khi `connect_async_tls_with_config`, cộng thêm trễ Delayed ACK 40–200ms cho gói chuột/phím/ACK nhỏ trên WSS.
  3. **Thiếu WebSocket Ping chủ động & backoff/reconnect**: Không gửi `WsMessage::Ping` dưới mốc idle timeout 100s của Cloudflare; `rendezvous_mediator` ngủ cứng 18s khi reset; `io_loop` không tự reconnect khi WSS đứt giữa phiên; `DEFAULT_ICE_SERVERS` chứa `stun.antisip.com:3478` bị timeout 100% từ mạng bệnh viện.
  4. **Chưa tận dụng Cone NAT bệnh viện trong kênh E2E**: Đo thực tế cho thấy Gateway bệnh viện (`14.224.151.22`) là Cone NAT bảo toàn port 1:1 và mở UDP outbound (`stun.l.google.com:19302` ~63.9ms), nhưng cơ chế nâng cấp WebRTC trong phiên (`LanWebrtc`) chỉ giới hạn cho LAN nội bộ.
- **Giải pháp triệt để (Resolution)**:
  - **Không mở thêm bất kỳ port nào (Zero New Ports)**: Giữ nguyên `danhba.bvkhanhhoa.cloud:443` + cấu hình Nginx/Go WS Proxy hiện hữu (`rustdesk-api-server-pro/docs/WAN_PROXY_TUNING.md`).
  - **Gia cố tầng WebSocket (`websocket.rs`, `stream.rs`, `rendezvous_mediator.rs`, `io_loop.rs`)**: Đặt `disable_nagle = true`; thêm `send_ping()` gửi mỗi `25s` ở cả `/ws/id` và `/ws/relay`; fast retry backoff `1s→8s` + invalidate route; tự kích hoạt `restarting-show` khi WSS rớt giữa phiên.
  - **Smart Routing & cắt chờ chết (`api_endpoint.rs`, `remote_endpoint.rs`, `client.rs`)**: Giảm `PROBE_TIMEOUT` còn `1000ms`, background refresh khi đang trên WAN, và bỏ tạo pre-auth WebRTC offer khi nối qua `is_public_hospital_ws()`.
  - **In-band E2E `WanWebrtc` (`message.proto`, `webrtc.rs`, `io_loop.rs`, `connection.rs`, `video_qos.rs`)**: Xóa `stun.antisip.com:3478`, lọc adapter ảo ở cả nhánh non-LAN, thêm bản tin `WanWebrtc` (field 36) trao đổi bất đồng bộ sau `PeerInfo` để nâng cấp lên Direct WebRTC/UDP P2P (timeout sạch 6s giữ WSS nếu UDP bị chặn), kèm giới hạn mềm runtime `30 FPS` trên WSS (không sửa `peers/*.toml`) và tự gỡ khi lên P2P.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **KHÔNG** bật Nagle (`disable_nagle = false`) trên bất kỳ transport WebSocket điều khiển từ xa thời gian thực nào.
  - Mọi kết nối WebSocket đi qua Cloudflare/Reverse Proxy **BẮT BUỘC** phải có Ping chủ động (`<= 25s–30s`) để không bị cắt ở ngưỡng idle 60s/100s.
  - Khi nâng cấp P2P sau đăng nhập (`WanWebrtc`) trên phiên đang phát video, **KHÔNG** dùng cơ chế chặn khung hình như `LanWebrtc` tiền đăng nhập; mọi bước gather/ICE/DTLS phải chạy bất đồng bộ và chỉ tạm dừng gửi outbound sau `Commit` cho tới `Accepted`.
  - Không thêm STUN server công cộng vào `DEFAULT_ICE_SERVERS` khi chưa kiểm chứng phản hồi thực tế từ mạng bệnh viện; không mở port inbound trái chính sách an ninh mạng khi Cone NAT + E2E ICE đã giải quyết được P2P.

---

### 🔴 LỖI 16: `cloudflared` rớt QUIC liên tục, máy LAN rò rỉ ra Cloudflare do `connect.bvkhanhhoa.cloud` đã bỏ, và ngập `TIME_WAIT` trên `172.16.3.28`

- **Ngày ghi nhận**: 2026-12-02
- **Phạm vi ảnh hưởng**: Máy chạy `cloudflared` (`10.0.1.10`), máy chủ API (`172.16.3.28:21114`), Windows/Flutter/Web Client trong LAN & WAN.
- **Triệu chứng (Symptom)**:
  - Log `cloudflared` liên tục ghi `failed to accept QUIC stream: timeout: no recent network activity`, `datagram manager error: timeout: no recent network activity`, `lookup region1.v2.argotunnel.com: i/o timeout`, và `read tcp 10.0.1.10:...->172.16.3.28:21114: wsarecv: ... failed to respond`.
  - Nhiều máy trạm nội bộ (`10.0.2.x`, `10.0.4.x`, `10.0.5.x`, kể cả `1.5.19`) xuất hiện trong log Cloudflare Tunnel đi qua `https://danhba.bvkhanhhoa.cloud/api/agent/deployment/ws` kèm lỗi `Incoming request ended abruptly: context canceled`.
  - Kiểm tra socket trong container `rustdesk-api` ghi nhận ~4.988 socket `TIME_WAIT`.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. `cloudflared` chạy mặc định `protocol=quic` (UDP 7844) qua firewall/NAT bệnh viện nên các luồng UDP bị cắt định kỳ mỗi vài phút, kèm DNS trên `10.0.1.10` phân giải `argotunnel.com` timeout và kết nối liên VLAN Windows `10.0.1.10 → 172.16.3.28:21114` bị kẹt pool `wsarecv`.
  2. Tên miền `connect.bvkhanhhoa.cloud` đã bị bỏ, nhưng [api_endpoint.rs](file:///d:/bvdkkh-remote/rustdesk/src/api_endpoint.rs), [remote_endpoint.rs](file:///d:/bvdkkh-remote/rustdesk/src/remote_endpoint.rs), [api_endpoint_selector.dart](file:///d:/bvdkkh-remote/rustdesk/flutter/lib/utils/api_endpoint_selector.dart), `cai_dat.bat` và `Program.cs` vẫn đặt làm endpoint LAN chính → probe `/healthz` thất bại trên toàn bộ máy LAN `1.5.19`, đẩy lưu lượng nội bộ chạy vòng qua Cloudflare Hong Kong.
  3. [deployment_agent.rs](file:///d:/bvdkkh-remote/rustdesk/src/deployment_agent.rs) tạo `reqwest::Client::new()` mới ở mọi lần `heartbeat` / `poll_jobs` / `update_status` / `send_log`, làm cạn dần bảng socket với hàng nghìn `TIME_WAIT`.
- **Giải pháp triệt để (Resolution)**:
  - Đổi primary LAN endpoint về `172.16.3.28` (`http://172.16.3.28:21114` và `172.16.3.28`) trong `api_endpoint.rs`, `remote_endpoint.rs`, `api_endpoint_selector.dart`, `cai_dat.bat` và `Program.cs`; chỉ giữ `connect.bvkhanhhoa.cloud` làm `LEGACY_INTERNAL` alias để tự động chuyển hướng cấu hình cũ khi máy ở trong LAN.
  - Tạo singleton `HTTP_CLIENT` (`pool_idle_timeout(20s)`, `pool_max_idle_per_host(2)`, `tcp_keepalive(15s)`, `timeout(30s)`) trong `deployment_agent.rs` cho các request API ngắn hạn (giữ client tách biệt cho download gói lớn).
  - Ép `cloudflared` chạy `--protocol http2` (TCP 443), cấu hình DNS ổn định (`1.1.1.1` / `8.8.8.8`), chỉnh `originRequest` keepalive (`30s`) hoặc tách Docker `cloudflared --protocol http2` ngay trên `172.16.3.28` trỏ `http://rustdesk-api:8080`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **KHÔNG** đặt domain không còn tồn tại hoặc phụ thuộc DNS external làm endpoint `INTERNAL` duy nhất khi đã có IP nội bộ tĩnh `172.16.3.28`; luôn đảm bảo `/healthz` LAN không phụ thuộc phân giải DNS bên ngoài.
  - **KHÔNG** gọi `reqwest::Client::new()` lặp đi lặp lại trong vòng lặp agent/heartbeat; luôn dùng shared pooled client.
  - **LUÔN** chạy `cloudflared` với `--protocol http2` trong môi trường doanh nghiệp/bệnh viện khi thấy lỗi QUIC `timeout: no recent network activity`.

---

### 🔴 LỖI 17: Thanh chuyển tab `Sổ địa chỉ` / `Thiết bị có thể truy cập` dùng `ReorderableListView` ngang gây xung đột kéo-thả & cuộn

- **Ngày ghi nhận**: 2026-12-03
- **Phạm vi ảnh hưởng**: Flutter Client (Desktop & Mobile), `flutter/lib/common/widgets/peer_tab_page.dart`, `flutter/lib/common/widgets/peer_category_selector.dart`.
- **Triệu chứng (Symptom)**:
  - Trên Mobile, thao tác vuốt ngang để chuyển sang các tab cuối (`Sổ địa chỉ`, `Thiết bị có thể truy cập`) bị kéo-thả sắp xếp lại thứ tự tab hoặc kích hoạt nhầm menu nhấn giữ.
  - Trên Desktop, 5 tab mang nhãn tiếng Việt đầy đủ bị kẹp chung hàng với thanh tìm kiếm và khóa cuộn (`NeverScrollableScrollPhysics`), làm khó bấm chọn các mục cuối ở cửa sổ vừa/nhỏ.
- **Nguyên nhân gốc rễ (Root Cause)**:
  - `_createSwitchBar` dùng `ReorderableListView` ngang bọc từng tab bằng `ReorderableDragStartListener` trên cùng một hàng với `GestureDetector(onLongPressDown/onLongPressUp)` và `PeerSearchBar`.
- **Giải pháp triệt để (Resolution)**:
  - Thay thế dãy tab kéo-thả ngang bằng `PeerCategorySelector` (`flutter/lib/common/widgets/peer_category_selector.dart`, tích hợp vào `flutter/lib/common/widgets/peer_tab_page.dart`):
    - Desktop: nút chọn danh mục mở menu dropdown (`showMenu`) + mục `Tùy chỉnh danh mục` mở hộp thoại checkbox và nút Lên/Xuống tường minh.
    - Mobile: nút chọn danh mục mở `showModalBottomSheet` (vùng chạm `>= 48dp`) cho phép chọn 1 chạm hoặc chuyển sang chế độ `Tùy chỉnh danh mục` với checkbox và nút Lên/Xuống.
    - Bỏ `GestureDetector` nhấn giữ trên Mobile ở `visibleContextMenuListener`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **KHÔNG** kết hợp kéo-thả sắp xếp (`ReorderableListView` / `ReorderableDragStartListener`) trực tiếp lên thanh tab điều hướng ngang chứa nhãn dài; luôn tách thao tác chuyển danh mục (1 chạm/dropdown) khỏi thao tác sắp xếp/ẩn-hiện (nút Lên/Xuống + checkbox trong hộp thoại/bottom sheet riêng).

---

### 🔴 LỖI 18: Bản Windows 7 (Sciter) bị lỗi font chữ tiếng Việt, ô vuông emoji và vỡ encoding PowerShell

- **Ngày ghi nhận**: 2026-12-03
- **Phạm vi ảnh hưởng**: Windows 7 Client (`win7-lts` — Sciter x86 trong `src/ui/`, `src/ui.rs`, `res/inline-sciter.py`) và hộp thoại báo sự cố (`support_dialog.ps1`, `CaiDat/src/support_dialog.ps1`).
- **Triệu chứng (Symptom)**:
  - Giao diện Sciter trên Windows 7 hiển thị sai dấu tiếng Việt (mojibake kiểu Windows-1252), nhảy font bitmap thô (`MS Sans Serif`) hoặc hiện ô vuông (`☐`) ở nút `Báo Sự Cố IT` và biểu tượng sao chép.
  - Hộp thoại `support_dialog.ps1` trên Windows 7 có thể hiển thị sai tiếng Việt có dấu khi chạy từ PowerShell 2.0/5.1.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Các file `src/ui/*.html` và lời gọi `frame.load_html(html.as_bytes(), ...)` trong `src/ui.rs` thiếu UTF-8 BOM (`0xEF 0xBB 0xBF`) và `<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />`, khiến Sciter 4.x giải mã theo codepage hệ thống (Windows-1252) thay vì UTF-8.
  2. `src/ui/common.css` không khai báo `font-family` hỗ trợ tiếng Việt và `file_transfer.css` dùng `font: system`, rơi về `MS Sans Serif` trên Win7.
  3. `src/ui/index.tis` dùng emoji HTML entities (`&#128203;`, `&#9888;`) không có glyph trên Windows 7 (thiếu `Segoe UI Emoji`).
  4. `support_dialog.ps1` lưu UTF-8 không BOM nên Windows PowerShell đọc sai encoding.
- **Giải pháp triệt để (Resolution)**:
  - Thêm `<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />` vào `src/ui/{index,cm,remote,install,chatbox}.html`.
  - Bổ sung UTF-8 BOM trong `src/ui.rs` trước `frame.load_html(...)` và đọc bằng `utf-8-sig` trong `res/inline-sciter.py`.
  - Ép `font-family: "Segoe UI", Tahoma, Arial, sans-serif;` trong `src/ui/common.css` và `file_transfer.css` (cùng monospace fallback cho ID trong `index.css`).
  - Thay thế `&#128203;` và `&#9888;` trong `src/ui/index.tis` bằng vector SVG (`svg_copy`, `svg_support_alert`).
  - Thêm UTF-8 BOM cho `support_dialog.ps1` và `CaiDat/src/support_dialog.ps1`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi tài liệu HTML/TIS nạp qua `sciter::Window::load_html` hoặc nhúng inline **BẮT BUỘC** phải có UTF-8 BOM + `<meta ... charset=utf-8>` và khai báo tường minh `font-family: "Segoe UI", Tahoma, Arial, sans-serif;` — không dùng `font: system` hay ký tự emoji (`&#128203;`, `&#9888;`) trong UI Windows 7.
  - Mọi script `.ps1` có tiếng Việt chạy trên Windows 7 PowerShell bắt buộc lưu ở định dạng **UTF-8 with BOM**.

---

### 🔴 LỖI 19: Client không tự động cập nhật do ghi đè cùng tag `v1.5.19`, timeout tải 30s và cạn kiệt GitHub API rate limit qua NAT

- **Ngày ghi nhận**: 2026-12-08
- **Phạm vi ảnh hưởng**: Toàn bộ máy trạm Windows đã cài `1.5.19` (`src/updater.rs`, `src/updater/artifact.rs`, `src/updater/download.rs`, `src/common.rs`, `trigger_build.ps1`, workflow release).
- **Triệu chứng (Symptom)**:
  - Dù đã build phát hành bản mới trên GitHub Releases được 2 ngày, các thiết bị đang chạy `1.5.19` không tự động nâng cấp và không báo lỗi rõ ràng trong log.
  - Nhiều máy tải dở hoặc không nhận bản cập nhật khi 200+ máy trạm cùng kiểm tra qua một IP NAT bệnh viện.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. **Ghi đè tài sản trên tag cũ (`v1.5.19`)**: Các bản build ngày 02/12 và 05/12 không tăng version (`Cargo.toml`, `flutter/pubspec.yaml`, workflow `VERSION` và `trigger_build.ps1` vẫn giữ `1.5.19`), chỉ ghi đè file trong release `v1.5.19`. Bộ kiểm tra `latest_release` (`number <= current`) và `do_check_software_update` (`>`) thấy `1.5.19 == 1.5.19` nên bỏ qua và ngủ 24 giờ.
  2. **Timeout mặc định 30s của `reqwest::blocking::Client`**: `ensure_verified_update_artifact()` gọi `client.get(download_url).send()` không đặt `.timeout(...)`, khiến file ~28 MB bị ngắt kết nối giữa chừng nếu tốc độ tải dưới ~937 KB/s.
  3. **Gọi lặp `api.github.com` (3 request/lần check)**: `do_check_software_update()` đã lấy danh sách releases (kèm `size`, `state`, `digest`), nhưng `bvdkkh_update_artifact_from_release()` lại thực hiện thêm `HEAD` probe (qua `create_http_client_with_url_strict`) và `GET /releases/tags/{tag}` không dùng cache, làm nhanh chóng cạn ngưỡng 60 req/giờ của GitHub khi chạy sau NAT.
  4. **Nuốt lỗi và xóa cache khi `update_new_version()` thất bại**: `update_new_version()` trả về `()` nên lỗi launch/session vẫn ngủ 24 giờ và xóa file đã kiểm tra SHA256.
- **Giải pháp triệt để (Resolution)**:
  - Tăng phiên bản lên `1.5.20` đồng bộ trên `Cargo.toml`, `Cargo.lock`, `libs/portable/Cargo.toml`, `flutter/pubspec.yaml`, `.github/workflows/flutter-build.yml`, `.github/workflows/flutter-tag.yml` và `trigger_build.ps1`.
  - Bổ sung kiểm tra an toàn vào `trigger_build.ps1`: đối chiếu `TagName` với `Cargo.toml` và chặn chạy nếu release tag đó đã có sẵn bộ binary Windows trừ khi truyền `-Force`.
  - Đặt timeout tải xuống `600s` + `User-Agent: BVDKKH-Remote` trong `src/updater/download.rs`.
  - Cache metadata artifact đã xác thực từ `latest_bvdkkh_release()` trong `src/updater/artifact.rs` để bỏ request thừa; giới hạn `?per_page=10`, timeout 30s và nhận diện rõ HTTP 403 rate-limit trong `src/common.rs`.
  - Trả về `ResultType<()>` từ `update_new_version()`, giữ nguyên file tải đã xác thực SHA256 khi lỗi tạm thời, và thêm backoff có jitter trong `src/updater.rs`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **KHÔNG BAO GIỜ** phát hành bản sửa lỗi mới bằng cách ghi đè asset lên tag release cũ; luôn tăng version trước khi chạy `trigger_build.ps1`.
  - Mọi request tải file nhị phân lớn qua `reqwest::blocking::Client` **BẮT BUỘC** đặt `.timeout(...)` đủ lớn (>= 600s) và tận dụng cache metadata từ lần gọi API đầu tiên để tránh vượt giới hạn rate limit của GitHub qua NAT.

---

### 🔴 LỖI 20: Tạo/giao/cập nhật công việc nội bộ trả HTTP 500 trên PostgreSQL do `Session.ForUpdate()` của XORM v1.3.4 chỉ hỗ trợ MySQL

- **Ngày ghi nhận**: 2026-12-11
- **Phạm vi ảnh hưởng**: Backend `rustdesk-api-server-pro` (`backend/app/controller/admin/tasks.go`) khi chạy với `DB_DRIVER=postgres` trên production (`172.16.3.28`).
- **Triệu chứng (Symptom)**:
  - Trên WebAdmin modal *"Tạo công việc nội bộ"*, bấm *"Lưu công việc"* khi có chọn *"Người phụ trách"* (hoặc thực hiện sửa đính kèm, giao việc, nhận/bắt đầu/hoàn thành công việc) bị báo lỗi đỏ: `"Không thể kết nối hoặc xử lý yêu cầu. Vui lòng thử lại."` (do `_requestError` gom mọi HTTP 500 vào thông báo chung).
  - Log container `rustdesk-api` ghi nhận: `[ERRO] ... Tasks database operation failed: only support mysql for update`.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Trong `xorm.io/xorm v1.3.4` (`internal/statements/query.go`), hàm `Statement.writeForUpdate()` kiểm tra `statement.dialect.URI().DBType != schemas.MYSQL` và trả về lỗi `"only support mysql for update"` cho mọi dialect khác, bao gồm PostgreSQL.
  2. `backend/app/controller/admin/tasks.go` gọi `Session.ForUpdate()` tại 2 nơi: `recordTaskAssignments` (khóa dòng `user` khi `DriverName() == "postgres"`) và `lockManualTaskForUpdate` (khóa dòng `manual_task` khi driver không phải SQLite).
  3. Bộ unit test SQLite không phát hiện ra vì SQLite bỏ qua `.ForUpdate()`.
- **Giải pháp triệt để (Resolution)**:
  - Thay `session.ID(...).ForUpdate().Get(...)` trong `lockManualTaskForUpdate` và `recordTaskAssignments` (`backend/app/controller/admin/tasks.go`) bằng raw SQL `session.SQL("SELECT id FROM " + c.Db.Quote(...) + " WHERE id = ? FOR UPDATE", id).Get(&lockedID)` (theo đúng pattern `it_duty.go`, bỏ qua `writeForUpdate()` của XORM trong khi vẫn chuyển `?` sang `$1`).
  - Bổ sung test `TestManualTasksPostgresLifecycle` trong `backend/app/tasks_test.go` (chạy khi có `TEST_POSTGRES_DSN`) để kiểm chứng toàn bộ vòng đời tạo, sửa, giao, nhận, bắt đầu và hoàn thành công việc trên PostgreSQL thật.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **KHÔNG BAO GIỜ** gọi `.ForUpdate()` của `xorm.io/xorm v1.3.4` trên codebase chạy PostgreSQL; luôn dùng raw SQL `SELECT ... FOR UPDATE` với `db.Quote(...)` khi cần khóa dòng trong transaction, và chạy test với PostgreSQL thật trước khi deploy thay đổi DB.

---

### 🔴 LỖI 21: `deploy_offline.ps1` tải nhầm image tag cũ (build 60 thay vì build 63) do `docker save` không chỉ định `:latest` và script server lấy dòng cuối bằng `tail -n 1`

- **Ngày ghi nhận**: 2026-12-11
- **Phạm vi ảnh hưởng**: Quy trình deploy offline `rustdesk-api-server-pro/deploy_offline.ps1` khi local Docker có nhiều tag trong cùng repository `rustdesk-api-server-pro`.
- **Triệu chứng (Symptom)**:
  - `deploy_offline.ps1` build và upload xong container image mới nhưng bước kiểm tra `/version.json` báo lỗi: `Deploy container xong nhung /version.json chua len build 63` (vẫn trả build `60`).
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Repository `rustdesk-api-server-pro` ở local có 3 tag: `bak-20261206`, `latest` (build `63`), và `pool-20261209` (build `60`).
  2. `deploy_offline.ps1` gọi `docker save -o ... $ImageName` không kèm `:latest`, nên `docker save` đóng gói cả 3 tag vào file `.tar.gz`.
  3. Trên server, script lấy `LOADED_REF` từ `docker load` bằng `sed -n 's/^Loaded image: //p' | tail -n 1`, chọn trúng dòng cuối theo thứ tự bảng chữ cái là `rustdesk-api-server-pro:pool-20261209` (build `60`) và ghi đè lên `latest` / `local-rustdesk-api:1.0`, bỏ lại image build `63` ở trạng thái không có tag (`RepoTags=[]`).
- **Giải pháp triệt để (Resolution)**:
  - Trong `deploy_offline.ps1`, chuẩn hóa `$ImageRef = "${ImageName}:latest"` (nếu chưa có tag) cho cả `docker build -t $ImageRef` và `docker save -o ... $ImageRef`, đồng thời lưu `$expectedImageId = docker image inspect $ImageRef --format '{{.Id}}'`.
  - Trên server, ưu tiên xác định và gắn tag theo đúng `$EXPECTED_IMAGE_ID` hoặc dòng `Loaded image: $IMAGE_REF` khớp chính xác, thay vì `tail -n 1`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Luôn truyền image reference có tag cụ thể (`repo:tag`) vào `docker build` và `docker save`; khi `docker load`, phải đối chiếu theo Image ID hoặc tag chính xác vừa build, tuyệt đối không dùng `tail -n 1`.


---

### 🔴 LỖI 22: Tài khoản không phải Admin có quyền tính năng (`devices:control`) vẫn bị Client và Backend chặn điều khiển

- **Ngày ghi nhận**: 2026-12-14
- **Phạm vi ảnh hưởng**: Flutter Client (Windows 10/11, Mobile), Win7 Sciter Client, Web Admin (`rustdesk_admin`), và Go Backend (`rustdesk-api-server-pro/backend`).
- **Triệu chứng (Symptom)**:
  - Trên Web Admin, tài khoản kỹ thuật viên (không tích `is_admin`) đã được cấp quyền `devices:view` và `devices:control` (hoặc `support:manage`), nhưng khi đăng nhập trên ứng dụng Client và bấm kết nối máy trạm thì bị chặn với thông báo *"Chỉ tài khoản Quản trị viên (Admin) mới có quyền điều khiển thiết bị khác!"*.
  - Hoặc khi bấm điều khiển / mở Web Client / xem thông báo hỗ trợ trên các luồng phụ, hệ thống vẫn kiểm tra cứng `isAdmin` thay vì kiểm tra `permissions` và phạm vi thiết bị được phép xem.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Flutter Client (`rustdesk/flutter/lib/common.dart`) kiểm tra cứng `!gFFI.userModel.isAdmin.value` trong `connect()`, đồng thời `UserPayload` và `UserModel` chưa parse/lưu danh sách `permissions`.
  2. Backend API `/api/login` (`app/service/user.go`) và `/api/currentUser` (`app/controller/api/user.go`, `internal/transport/httpdto/user.go`) chỉ trả `is_admin` mà thiếu `is_super_admin` và `permissions`. Ngoài ra `EncodePermissions([]string{})` lưu `""` nên khi Admin bỏ tích toàn bộ quyền, `HasPermission` lại fallback về quyền mặc định.
  3. Các endpoint `/api/devices/{id}/control-password`, `/admin/devices/{id}/control-password`, `/admin/devices/{id}/wol`, `/admin/devices/{id}/power`, `/admin/web-client/ticket`, `/admin/web-client/exchange`, `/admin/web-client/authorize`, `/api/support/ticket/feed` chưa kiểm tra thống nhất theo `HasPermission(PermDevicesControl)` / `PermSupportManage` + phạm vi thiết bị được thấy (`CanUserSeeDevice`).
  4. Tầng Rust/Sciter (`src/client.rs` dùng `ADMIN_MASTER_SECRET`, `src/ui/index.tis` `createNewConnect`) và Web Admin (`ConnectOptionDialog` fallback sang `deriveDevicePassword` khi bị 403, `app_router.dart`, `admin_scaffold.dart`) chưa đồng bộ kiểm tra quyền tính năng.
- **Giải pháp triệt để (Resolution)**:
  - **Backend**: Bổ sung `IsEffectiveSuperAdmin()`, `IsEffectiveAdmin()`, sửa `EncodePermissions` để phân biệt `nil` vs `"[]"`; thêm `app/service/device_access.go` (`CanUserSeeDevice`, `CanUserControlDevice`); trả `permissions` & `is_super_admin` trong `/api/login` và `/api/currentUser`; bảo vệ đồng bộ `/api/devices/{id}/control-password` (GET+POST), `/admin/devices/{id}/control-password`, WOL, Power, Web Client handoff, và `/api/support/ticket/feed` (`RequirePermission(PermSupportManage)`).
  - **Flutter Client & Rust/Sciter**: Parse `permissions` trong `UserPayload`, `UserModel`, `src/hbbs_http/account.rs`, `src/ui/index.tis`; kiểm tra `canControlDevices` + xác minh quyền thiết bị đích qua `requestDeviceControlAccess` (`lib/utils/device_control_access.dart`) trước khi kết nối; khóa `ADMIN_MASTER_SECRET` trong `src/client.rs` chỉ cho tài khoản Admin (`local_user_is_admin()`); cập nhật `createNewConnect` trong `src/ui/index.tis` và regenerate `src/ui/inline.rs`.
  - **Web Admin**: Kiểm tra `AppPermissions.devicesControl` trên `devices_page.dart`, `device_desktop_table.dart`, `device_mobile_card.dart`, `device_detail_dialog.dart`, `connect_option_dialog.dart`, `quick_connect_dialog.dart`, `admin_scaffold.dart`, `app_router.dart`; không fallback `deriveDevicePassword` khi server trả `denied: true`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **KHÔNG BAO GIỜ** kiểm tra cứng `isAdmin` cho các tính năng đã có mã quyền RBAC (`devices:control`, `devices:view`, `support:manage`, v.v.); luôn kiểm tra đồng thời `HasPermission(<perm>)` và phạm vi tài nguyên (`CanUserSeeDevice`) ở cả Client lẫn Backend, đồng thời không fallback sang Master Secret hay dẫn xuất mật khẩu cục bộ khi server từ chối quyền.

---

### 🔴 LỖI 23: Build CI GitHub Actions thất bại trên Windows (`unzip: command not found`) và Android (`Maven Central HTTP 429 Too Many Requests`)

- **Ngày ghi nhận**: 2026-12-14
- **Phạm vi ảnh hưởng**: GitHub Actions workflows (`.github/workflows/flutter-build.yml`, `.github/workflows/bridge.yml`) trên `windows-2022` (x64 & Win7 `i686`) và Ubuntu Android builders (`armv7`, `x86_64`, `aarch64`, `universal`).
- **Triệu chứng (Symptom)**:
  1. Job Windows `x86_64-pc-windows-msvc` chết ngay ở bước `Install flutter` / `Precache Windows Engine`:
     `setup.sh: line 52: unzip: command not found` -> `The term 'flutter' is not recognized`.
  2. Job Windows 7 `i686-pc-windows-msvc` biên dịch Rust xong 17m24s nhưng chết ngay sau khi tải `usbmmidd_v2.zip`:
     `unzip: command not found` (`exit code 127`).
  3. Các job Android (`x86_64`, `armv7`) biên dịch Rust NDK xong nhưng thất bại ở `Gradle task 'assembleRelease'`:
     `Could not GET 'https://repo.maven.apache.org/maven2/org/jetbrains/kotlin/kotlin-gradle-plugins-bom/...'. Received status code 429 from server: Too Many Requests`.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Runner `windows-2022` mới (`20261207.389.1`, Git for Windows `2.56.1`) đã bỏ lệnh `unzip` khỏi Git Bash. Các bản `subosito/flutter-action` cũ (`v2.12.0` / `v2` trỏ trước `v2.24.0`) và các bước `shell: bash` gọi `unzip usbmmidd_v2.zip` đều thất bại vì không có fallback sang `tar.exe` / PowerShell `Expand-Archive`.
  2. Nhiều job Android chạy song song trên GitHub Actions không có Gradle cache cùng tải plugin Kotlin DSL cho `flutter_tools/gradle` từ `plugins.gradle.org/m2` (redirect sang `repo.maven.apache.org/maven2`), bị Maven Central chặn rate limit `429 Too Many Requests`.
- **Giải pháp triệt để (Resolution)**:
  - Cập nhật tất cả `subosito/flutter-action` trong `.github/workflows/bridge.yml` và `.github/workflows/flutter-build.yml` lên `@65e5822761c45b7f5db6a348c78e39e77e3ff2dc # v2.24.0` (PR #409 dùng `tar.exe` trên Windows).
  - Thay `unzip usbmmidd_v2.zip` trong job Windows x86 Sciter bằng `powershell.exe -NoProfile -Command "Expand-Archive -Path ./usbmmidd_v2.zip -DestinationPath . -Force"`.
  - Bổ sung mirror Maven Central chính thức của Google (`https://maven-central.storage-download.googleapis.com/maven2`) vào `flutter/android/settings.gradle`, `flutter/android/build.gradle`, và `~/.gradle/init.d/maven-mirror.gradle` (qua `gradle.beforeSettings` + `gradle.beforeProject` dùng `java.net.URI.create(...)`, tránh chạm `proj.repositories` do `flutter_tools/gradle/settings.gradle.kts` ép `RepositoriesMode.FAIL_ON_PROJECT_REPOS`).
  - Thêm `actions/cache@caa296126883cff596d87d8935842f9db880ef25 # v5.1.0` cho `~/.gradle/caches` và `~/.gradle/wrapper`, kèm helper retry 3 lần (backoff `25s`/`50s`) cho `flutter build apk`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **KHÔNG** dùng lệnh `unzip` trong các bước `shell: bash` trên runner Windows (`windows-2022`+); luôn dùng PowerShell `Expand-Archive` hoặc `tar.exe`, và giữ `subosito/flutter-action >= v2.24.0`.
  - **KHÔNG** sửa `proj.repositories` trong Gradle init script khi dùng chung với `flutter_tools/gradle` (`FAIL_ON_PROJECT_REPOS`); chỉ cấu hình mirror trong `beforeSettings` (`pluginManagement` + `dependencyResolutionManagement`, giữ `gradlePluginPortal()` và dùng `java.net.URI.create(...)`) và `beforeProject` (`buildscript.repositories`).
  - Luôn bật Gradle cache + Google Maven Central mirror + retry cho mọi job Android CI chạy song song.

---

### 🔴 LỖI 24: Docker build `rustdesk-api-server-pro` thất bại ở `TestSupportFeedRoutesRequireAdmin` (`403`) và `TestConcurrentTaskClaim` (`SQLITE_BUSY` / kẹt transaction)

- **Ngày ghi nhận**: 2026-12-14
- **Phạm vi ảnh hưởng**: Backend Go (`rustdesk-api-server-pro/backend`) — `db/db.go`, `app/controller/admin/support_ticket.go`, `app/service/sqlite.go`, `app/service/manual_task_number.go`.
- **Triệu chứng (Symptom)**:
  1. `TestSupportFeedRoutesRequireAdmin//admin/support/tickets/feed/support-tech`: trả về `403 Forbidden` thay vì `200`.
  2. `TestConcurrentTaskClaim`: 2 goroutine gọi `POST /admin/tasks/{id}/claim` đồng thời trên SQLite đều trả `500` hoặc `[500 503]` kèm log:
     `Tasks database operation failed: database is locked (5) (SQLITE_BUSY)` và `SQL logic error: cannot start a transaction within a transaction (1)`.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. `SupportTicketsController.HandleFeed()` (`backend/app/controller/admin/support_ticket.go:245`) vẫn kiểm tra cứng `if !c.IsAdmin()` dù `route.go` đã chuyển sang `RequirePermission(model.PermSupportManage)`.
  2. `db.NewEngine()` (`backend/db/db.go`) mở `modernc.org/sqlite` với `MaxOpenConns(100)`, không có `PRAGMA busy_timeout` (`0ms`) và không bật `PRAGMA journal_mode=WAL`. Khi kết nối đọc (`AdminAuthWithDBRetry`) giữ SHARED lock lúc `session.Commit()` chạy trên kết nối khác, `(t *tx) Commit()` của `modernc.org/sqlite` trả `SQLITE_BUSY` mà **không rollback** transaction đang mở, khiến `database/sql` trả kết nối còn kẹt write-transaction về pool và làm sập mọi lần retry sau (`cannot start a transaction within a transaction`). Ngoài ra `CreateManualTaskWith()` dùng `db.Transaction` thay vì `WithSQLiteWriteTx`.
- **Giải pháp triệt để (Resolution)**:
  - `backend/app/controller/admin/support_ticket.go`: Thay `if !c.IsAdmin()` trong `HandleFeed()` bằng `user := c.GetUser(); if user == nil || !user.HasPermission(model.PermSupportManage)`.
  - `backend/db/db.go`: Thêm `sqliteDSNWithPragmas()` gắn `_pragma=busy_timeout(5000)&_pragma=synchronous(NORMAL)` vào mọi kết nối SQLite; chạy `PRAGMA journal_mode=WAL;` 1 lần cho file DB trong `NewEngine()`, và giới hạn pool SQLite `SetMaxIdleConns(4)` / `SetMaxOpenConns(16)`.
  - `backend/app/service/sqlite.go`: Rollback tường minh nếu `session.Commit()` trả lỗi trong `WithSQLiteWriteTx`.
  - `backend/app/service/manual_task_number.go`: Dùng `WithSQLiteWriteTx` trong `CreateManualTaskWith`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Khi thêm/chuyển route sang RBAC (`RequirePermission`), **BẮT BUỘC** rà soát và loại bỏ mọi `if !c.IsAdmin()` thừa bên trong controller handler.
  - Mọi `xorm.NewEngine("sqlite", ...)` phải bật `_pragma=busy_timeout(...)` trong DSN và `PRAGMA journal_mode=WAL;` cho file DB, đồng thời luôn rollback tường minh nếu `session.Commit()` thất bại trên SQLite để không rò rỉ transaction mở vào connection pool.

---

### 🔴 LỖI 25: Kẹt màn hình đen `"Đang tải luồng hình ảnh từ máy trạm"` (`0 FPS`) trên cả WebAdmin và Native Client sau khi nâng cấp `LAN WebRTC/UDP`

- **Ngày ghi nhận**: 2026-12-15
- **Phạm vi ảnh hưởng**: Native Client (`rustdesk/src/client/io_loop.rs`) và WebAdmin (`rustdesk-api-server-pro/rustdesk_admin/lib/features/remote/data/...`).
- **Triệu chứng (Symptom)**:
  - Trên WebAdmin: Trạng thái hiện `Đã kết nối · 0 ms` (chấm xanh), HUD đã nhận độ phân giải máy trạm (ví dụ `1360 x 768` cho `nhi-hc2`), nhưng `FPS Thực tế: 0 FPS` (đỏ) và màn hình treo vĩnh viễn ở `"Đang tải luồng hình ảnh từ máy trạm"`.
  - Trên Native Client: Log cho thấy TCP hole punch thành công (`< 1ms`), nâng cấp lên `LAN WebRTC/UDP`, nhận được `PeerInfo`, nhưng sau đó **0 video frame / 0 audio / 0 clipboard / 0 TestDelay** đến được client. Sau ~5–7s `webrtc-ice` chuyển `disconnected`, ~10s báo `Peer stopped answering, reconnecting`, khi đóng `pc.close()` văng `mux: no endpoint for packet starting with 23`, rồi kết nối lại và lặp lại vòng treo vô hạn.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Không phải lỗi lệch phiên bản `1.5.21 -> 1.5.19` (client `1.5.19`/`1.5.20`, `1.5.21` và Chrome WebAdmin đều bị y hệt khi kết nối tới máy trạm `10.0.4.47` sau khi bật `LAN WebRTC/UDP`), mà do kênh `LAN WebRTC/UDP` + SCTP DataChannel bị tắc/mất luồng media sau `PeerInfo` (SCTP HoL blocking / mất gói UDP burst lớn với `set_no_congestion_control(true)` trên đường truyền tới máy trạm).
  2. **Native Client (`src/client/io_loop.rs`)**: Không có bộ theo dõi timeout first-frame sau khi nâng cấp `LAN WebRTC/UDP` và không có cooldown theo peer khi `LAN WebRTC/UDP` kẹt trước frame đầu tiên; mỗi lần `Peer stopped answering, reconnecting` lại ép nâng cấp lại chính đường `LAN WebRTC/UDP` đang lỗi nên lặp vô hạn thay vì giữ kết nối TCP punch hoạt động bình thường.
  3. **WebAdmin (`lan_webrtc_web.dart` + `rustdesk_connection.dart`)**: `LanWebrtcTransport` không lắng nghe `oniceconnectionstatechange` / `onconnectionstatechange`, và `RustDeskConnection` không có watchdog first-frame sau `useWebrtc()` cũng như không có cơ chế tự động fallback về WebSocket relay (kèm cooldown theo peer), khiến WebAdmin bị treo vĩnh viễn ở màn hình chờ video.
- **Giải pháp triệt để (Resolution)**:
  - `rustdesk/src/client/io_loop.rs`:
    - Thêm `LAN_WEBRTC_FALLBACK_UNTIL` (cooldown 600s theo `peer_id`), `LAN_WEBRTC_FIRST_FRAME_TIMEOUT` (6s), `lan_webrtc_upgraded_at` và `awaiting_windows_session`.
    - Nếu nâng cấp `LAN WebRTC/UDP` thất bại/đóng trước `VideoFrame` đầu tiên, hoặc quá 6s sau `PeerInfo` (hoặc sau `SelectedSid` nếu có chọn Windows session) không nhận được frame đầu tiên, tự động đánh dấu cooldown cho peer đó và reconnect về TCP/relay (bỏ qua `lan_upgrade` trong thời gian cooldown).
  - `rustdesk-api-server-pro/rustdesk_admin`:
    - `lan_webrtc_web.dart` / `lan_webrtc_stub.dart` / `websocket_transport.dart`: Bổ sung callback `onConnectionStateChange` từ `RTCPeerConnection.oniceconnectionstatechange` và `onconnectionstatechange` (`failed`/`closed` tự đóng và báo state).
    - `rustdesk_connection.dart`: Bổ sung watchdog first-frame (6s), theo dõi `disconnected` grace (3s) / `failed` / `closed` trước frame đầu tiên, phát event `transport_fallback`, lưu cooldown 10 phút theo `peerId` (`_lanWebrtcFallbackUntil`), và tự động kết nối lại qua WebSocket relay (bỏ qua `lanWebrtcOffer` khi đang trong cooldown).
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi nâng cấp transport phụ thuộc UDP/WebRTC (`LAN WebRTC/UDP`) trên cả Native Client và WebAdmin **BẮT BUỘC** phải có watchdog xác nhận nhận được `VideoFrame` đầu tiên (hoặc lỗi/ngắt kênh) và cơ chế tự động fallback + cooldown theo peer về đường TCP/WebSocket nền đã ổn định; không bao giờ để vòng reconnect lặp lại vô hạn trên cùng một đường UDP vừa treo.

---

### 🔴 LỖI 26: Lệch byte header/channel giữa WebAdmin Dart và Rust `bvdkkh-proto`, và treo WS close handshake trên `bvdkkh-relay`

- **Ngày ghi nhận**: 2026-12-19
- **Phạm vi ảnh hưởng**: `bvdkkh-relay`, `bvdkkh-host`, `bvdkkh_admin` (`BvdkkhFrame`, `BvdkkhRemoteConnection`, `FileTransferService`).
- **Triệu chứng (Symptom)**:
  - WebAdmin gọi nhầm `/ws/id` (HTTP 404), không xin JWT qua `POST /api/remote/session-token`, gửi `auth_request` dạng rõ thiếu X25519/ChaCha20-Poly1305.
  - `BvdkkhFrame` phía Dart ghi `flags` 2 byte (`uint16 BE` vào `[4..6]`) và đánh số `BvdkkhChannel` lệch hoàn toàn so với Rust `bvdkkh-proto::Channel` (`Control=1..Signaling=10`).
  - `bvdkkh-relay` drop socket ngay khi nhận `Message::Close` mà không gọi `stream.close().await`, khiến client đóng WS bị chờ/lỗi close handshake.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. `bvdkkh_remote_protocol.dart` và `bvdkkh-proto/src/frame.rs` được viết tách biệt ở các pha đầu mà chưa có bài test E2E chéo ngôn ngữ trực tiếp.
  2. `WsFrameAdapter` trả `Poll::Ready(None)` khi gặp `Message::Close`, các vòng lặp trong `engine.rs` thoát thẳng nên bỏ qua `Sink::poll_close`.
  3. `FileTransferService` nhân bản `sessionId`/`sessionToken` cho kết nối phụ khi phiên desktop đang mở, dẫn đến xung đột `session_id` trên Relay.
- **Giải pháp triệt để (Resolution)**:
  - Chuẩn hóa `bvdkkh_remote_protocol.dart` (`flags: u8` tại `[4]`, reserved `0` tại `[5]`, kênh `1..10`, `RemoteControlKey` `snake_case`, `FileChunk` 13B, `AudioFrame` 14B `Pcm16=2`, `PingPayload` 9B).
  - Thêm `BvdkkhEphemeralKeyPair` (X25519) + `BvdkkhSessionCipher` (ChaCha20-Poly1305) trong `bvdkkh_session_crypto.dart`; gọi `POST /api/remote/session-token` trước khi mở phiên trên `/ws/bvdkkh/signal` & `/ws/bvdkkh/relay`.
  - Chia sẻ kết nối cha trong `FileTransferService` khi desktop session đã `connected`.
  - Gọi `let _ = stream.close().await;` ở cuối 3 vòng lặp trong `bvdkkh-relay/src/engine.rs` (đã xác minh live WS close handshake hoàn tất trong **3 ms**).
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi thay đổi giao thức nhị phân `BK` v1 hoặc E2EE giữa Rust và Dart **BẮT BUỘC** phải kiểm chứng bằng E2E chéo ngôn ngữ live (`Dart -> Go Proxy -> Docker Relay -> bvdkkh-host.exe`), và mọi handler WebSocket server phải gọi `stream.close().await` trước khi drop socket.

---

### 🔴 LỖI 27: Intel QuickSync / Hardware MFT trả `0xC00D6D77` (`MF_E_TRANSFORM_ASYNC_LOCKED`), deadlock `GetEvent()`, và `0xC00D6D61` (`MF_E_TRANSFORM_STREAM_CHANGE`)

- **Ngày ghi nhận**: 2026-12-19
- **Phạm vi ảnh hưởng**: `bvdkkh-core/crates/bvdkkh-codec/src/win_mf.rs`, `bvdkkh-host/src/host_session.rs`.
- **Triệu chứng (Symptom)**:
  - `probe_mf_hw_codecs()` phát hiện đúng `[H264, H265, Vp9]` trên GPU Intel nhưng `CodecStatus` live vẫn báo `hw=false` (fallback về `OpenH264`).
  - Smoke test MFT báo:
    1. `SetInputType: The caller does not appear to support this transform's asynchronous capabilities. (0xC00D6D77)`
    2. Khi chỉ unlock async mà không giữ lại token `METransformNeedInput`, vòng `encode_bgra()` frame #2 bị deadlock trong `GetEvent(0)`.
    3. Trên H.264 MFT, `ProcessOutput` frame #2 trả `A stream change has occurred. (0xC00D6D61)`.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Hardware MFT trên Windows 10/11 (Intel QuickSync, NVENC, AMD AMF) là **async MFT** yêu cầu gọi `GetAttributes()->SetUINT32(MF_TRANSFORM_ASYNC_UNLOCK, 1)` và điều phối sự kiện qua `IMFMediaEventGenerator`.
  2. `MFStartup` ban đầu truyền nhầm `MF_API_VERSION` thay vì `MFSTARTUP_FULL` và không dùng RAII guard cho `MFShutdown()`.
  3. Bỏ qua `METransformNeedInput` thứ hai mà không tăng bộ đếm slot khiến MFT và caller chờ nhau vĩnh viễn.
  4. H.264 QuickSync MFT phát `MF_E_TRANSFORM_STREAM_CHANGE` trước sample đầu tiên để thương lượng lại `GetOutputAvailableType(0, 0)`.
  5. Do MFT phần cứng buffer 2–4 frame trước keyframe đầu tiên, vòng capture chỉ gửi khi `changed || need_key` sẽ kẹt nếu màn hình tĩnh.
- **Giải pháp triệt để (Resolution)**:
  - `win_mf.rs`: Dùng `MfStartupGuard` với `MFSTARTUP_FULL`, kiểm tra `MFT_OUTPUT_STREAM_PROVIDES_SAMPLES`, đọc `MFSampleExtension_CleanPoint` cho keyframe VP9/AV1, mở khóa `MF_TRANSFORM_ASYNC_UNLOCK` + `IMFMediaEventGenerator` với bộ đếm `pending_input_slots`, đặt `MF_LOW_LATENCY = 1` và `MF_MT_FRAME_SIZE` (cho decoder HEVC/VP9), xử lý `MF_E_TRANSFORM_STREAM_CHANGE` bằng `GetOutputAvailableType(0, 0)` → `SetOutputType(0, ...)` (và thử lại `ProcessOutput` ngay trên decoder).
  - `host_session.rs`: Bỏ qua `encoded.data.is_empty()`, dùng `warmup_frames` (8 frame khi khởi tạo/đổi codec, 6 frame khi đổi kích thước/cần keyframe) và **giảm dần từng frame** (`saturating_sub(1)`, không reset về 0 ngay frame đầu) để đẩy đủ pipeline cho cả encoder và decoder H.265/VP9 khi màn hình tĩnh.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi encoder/decoder Windows Media Foundation phần cứng (`MFT_ENUM_FLAG_HARDWARE`) **BẮT BUỘC** hỗ trợ `MF_TRANSFORM_ASYNC_UNLOCK` + `IMFMediaEventGenerator` có giữ token `pending_input_slots`, xử lý `MF_E_TRANSFORM_STREAM_CHANGE`, đặt `MF_MT_FRAME_SIZE` trên input media type của decoder, và **BẮT BUỘC** kiểm chứng trực tiếp bằng `probe_and_encode_hw_mft_smoke` + `hw_mft_encode_decode_roundtrip_smoke` (`--ignored --nocapture`) + E2E live `bvdkkh_bridge.dll` xác nhận `codec_hw=true`.

---

### 🔴 LỖI 28: Host chạy với token rỗng và báo sai "bad JSON" khi backend công cộng trả HTTP 530 (Cloudflare error 1033)

- **Ngày ghi nhận**: 2026-12-21
- **Phạm vi ảnh hưởng**: `bvdkkh-host` (`main.rs`, `host_session.rs`).
- **Triệu chứng (Symptom)**:
  - `Backend /api/agent/register unavailable ... register_agent_http bad JSON (HTTP 530): error decoding response body`.
  - `Signaling registration failed; retrying err=websocket error: HTTP error: 530` lặp vô hạn.
  - `Inventory sync failed ... http://172.16.3.28:21114/api/sysinfo` dù host đã chuyển sang endpoint công cộng.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Máy ngoài LAN nên probe `172.16.3.28` thất bại và host chọn `https://danhba.bvkhanhhoa.cloud`; Cloudflare trả `530 / error code: 1033` (tunnel `cloudflared` phía server không chạy) với body văn bản, không phải JSON.
  2. `register_agent_http` luôn parse body bằng `.json()` nên báo sai nguyên nhân.
  3. `/api/agent/register` chỉ gọi một lần; khi lỗi, host tiếp tục với `device_jwt` rỗng nên signaling không bao giờ xác thực được.
  4. Heartbeat/inventory/deployment dùng `args.api_base` (LAN) thay vì endpoint đã chọn.
- **Giải pháp triệt để (Resolution)**:
  - `host_session.rs`: đọc body dạng text, báo `HTTP 530 (Cloudflare origin/tunnel unavailable)` kèm nội dung; không retry signaling khi bị `unauthorized`.
  - `main.rs`: vòng lặp chọn lại endpoint (LAN/public) + đăng ký lại với backoff 1→30s cho tới khi có token; các tác vụ nền dùng `effective_api_base`; khi signaling bị từ chối thì tự đăng ký lại lấy token mới.
  - Đã xác minh live: log hiện `HTTP 530 (Cloudflare origin/tunnel unavailable): error code: 1033` và thử lại backoff 1/2/4/8s.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi client gọi API backend **KHÔNG** được giả định body là JSON khi status không thành công; luôn đọc text trước và hiển thị mã lỗi/nội dung thật.
  - Không bao giờ khởi động signaling với token rỗng; phải có vòng đăng ký lại có backoff và dùng cùng một `effective_api_base` cho mọi tác vụ nền.

---

### 🔴 LỖI 29: Lỗi font tiêu đề cửa sổ `BVÄKKH - Remote` và bấm `"Cài đặt vào máy"` báo `(-1)` trong bản Portable

- **Ngày ghi nhận**: 2026-12-21
- **Phạm vi ảnh hưởng**: `bvdkkh-client/windows/runner/{CMakeLists.txt,main.cpp,flutter_window.cpp,Runner.rc}`, `bvdkkh-client/lib/{main.dart,features/client/domain/peer_models.dart,features/client/presentation/bloc/client_bloc.dart}`, `bvdkkh-bridge/src/local_ops.rs`, `bvdkkh-portable/src/{installer.rs,progress_ui.rs}`.
- **Triệu chứng (Symptom)**:
  - Thanh tiêu đề cửa sổ Windows của Flutter client hiển thị sai ký tự `BVÄKKH - Remote` thay vì `BVĐKKH - Remote`.
  - Khi chạy bản Portable và bấm nút `"Cài đặt vào máy"`, thanh thông báo hiện `"Không thể khởi chạy trình cài đặt (-1)"`.
  - Giao diện Portable hiển thị ID mặc định `102938475` và không đọc được đầy đủ trạng thái `bvdkkh-host` cục bộ.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. `bvdkkh-client/windows/runner/CMakeLists.txt` thiếu cờ `/utf-8` cho MSVC nên các file `.cpp` UTF-8 không BOM bị đọc theo codepage Windows-1252 (`Đ` -> `Ä` + `0x90`), và `Runner.rc` dùng codepage `1252` (`040904e4`) thay vì Unicode `1200` (`040904b0`).
  2. `bvdkkh-portable` truyền tham số dạng 2 token (`--launcher-exe <path> --data-dir <path>`), trong khi `LaunchOptions.fromArgs` chỉ parse dạng 1 token (`--launcher-exe=...`, `--data-dir=...`), làm `launcherExe` và `dataDir` bị rỗng -> `ShellExecuteW` chạy tên file tương đối `'BVDKKH-Remote.exe'` không tồn tại và trả `-1`.
  3. `HostLocalStatus.fromJson` đọc phẳng thay vì mở lớp `json['status']` từ `bvdkkh_agent::ipc_types::IpcResponse` (và các field `has_custom_password`, `privacy_curtain_active`, `host_ready`, `peer_ip`, `state`).
- **Giải pháp triệt để (Resolution)**:
  - Thêm `/utf-8` vào `windows/runner/CMakeLists.txt`, đổi chuỗi tiếng Việt trong `main.cpp` / `flutter_window.cpp` sang `\uXXXX` escape, và đổi `Runner.rc` sang `040904b0` / `1200`.
  - Cập nhật `LaunchOptions.fromArgs` hỗ trợ cả `--flag=value` lẫn `--flag value`, `HostLocalStatus.fromJson` unwrap `status` tương thích cả payload phẳng lẫn lồng, `local_ops::shell_execute` truyền `lpDirectory` và trả mã lỗi Win32 chi tiết, và `bvdkkh-portable` dùng `IsUserAnAdmin()`, `CREATE_NO_WINDOW`, `PID ne <self>`, `KEY_WOW64_64KEY`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi target C++ Win32 trên MSVC dùng chuỗi Unicode/tiếng Việt **BẮT BUỘC** bật `/utf-8` và dùng `\uXXXX` escape cho string literal rộng `L"..."`.
  - Mọi cặp launcher ↔ child UI **BẮT BUỘC** có unit test kiểm tra cả 2 định dạng CLI (`--flag=val` và `--flag val`) và parse đúng schema `IpcResponse` thực tế từ Rust host.

---

### 🔴 LỖI 30: Dịch vụ Windows `BVDKKH-Remote` treo 45s / timeout `Event ID 7009` khi cài đặt vì `bvdkkh-host --service` gọi `BVDKKH-Remote.exe --get-id` trước khi kết nối SCM

- **Ngày ghi nhận**: 2026-12-21
- **Phạm vi ảnh hưởng**: `bvdkkh-host/src/{main.rs,upgrade.rs}`, `bvdkkh-portable/src/{main.rs,installer.rs}`.
- **Triệu chứng (Symptom)**:
  - Cửa sổ cài đặt treo ở bước `"Đang khởi động dịch vụ BVDKKH-Remote (kiểm tra 45s)..."` rồi báo lỗi `"Dịch vụ BVDKKH-Remote không phản hồi sau 45 giây; đã tự động khôi phục bản cũ."`.
  - Windows System Event Log ghi nhận `Event ID 7009`: `A timeout was reached (180000 milliseconds) while waiting for the BVĐKKH - Remote Service service to connect.`
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Trong `bvdkkh-host/src/main.rs`, trước khi vào `HostMode::Service` để gọi `StartServiceCtrlDispatcherW`, hàm `main()` chạy `probe_legacy_exe_id(C:\Program Files\BVDKKH-Remote\BVDKKH-Remote.exe)`.
  2. Trình cài đặt v2 đã chép chính SFX launcher (`bvdkkh-portable`) vào `BVDKKH-Remote.exe`. Do `bvdkkh-portable` chưa xử lý cờ `--get-id`, lời gọi `BVDKKH-Remote.exe --get-id` đã rơi vào nhánh `run_installed_ui`, khởi chạy `bvdkkh-client.exe --get-id` trong Session 0 và chờ vô hạn trên `child.wait()`, làm `bvdkkh-host.exe --service` không bao giờ kết nối được SCM.
  3. Ngoài ra `run_host_daemon` chỉ mở `spawn_ipc_server` sau vòng retry `/api/agent/register`, nên khi ngoại tuyến/HTTP 530 thì `bvdkkh_ipc.json` không được tạo.
- **Giải pháp triệt để (Resolution)**:
  - `bvdkkh-host/src/main.rs`: Với `HostMode::Service`, gọi `run_as_windows_service` (`StartServiceCtrlDispatcherW`) **ngay lập tức** trước khi resolve identity/network; nếu `bvdkkh_identity.json` đã có mã 9 chữ số thì bỏ qua `probe_legacy_exe_id` và `lookup_id_from_backend`; đưa `spawn_ipc_server` & `spawn_lan_discovery_responder` lên đầu `run_host_daemon` trước vòng retry backend.
  - `bvdkkh-host/src/upgrade.rs` & `bvdkkh-portable/src/installer.rs`: Kiểm tra footer `BKSFX01\0` để bỏ qua v2 SFX và giới hạn timeout 3s (`CREATE_NO_WINDOW`) khi probe `--get-id`.
  - `bvdkkh-portable/src/main.rs`: Bổ sung xử lý trực tiếp `--get-id` không mở GUI.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Khi chạy dưới `HostMode::Service`, tiến trình **BẮT BUỘC** gọi `StartServiceCtrlDispatcherW` và báo `SERVICE_RUNNING` trong < 1 giây trước mọi thao tác I/O mạng hoặc spawn tiến trình con.
  - Mọi lệnh gọi `--get-id` trên file `.exe` bên ngoài **BẮT BUỘC** kiểm tra chữ ký `BKSFX01\0` và đặt timeout cứng (`<= 3s`) để không bao giờ treo Session 0.


---

### 🔴 LỖI 31: Phím tắt `F8` / `Ctrl+Alt+H` không mở được hộp thoại Báo sự cố IT trên `bvdkkh-client`

- **Ngày ghi nhận**: 2026-12-21
- **Phạm vi ảnh hưởng**: `bvdkkh-client/windows/runner/flutter_window.{h,cpp}`, `bvdkkh-client/lib/main.dart`, `bvdkkh-client/lib/features/client/presentation/pages/client_home_page.dart`, `bvdkkh-host/src/win7_ui.rs`.
- **Triệu chứng (Symptom)**:
  - Nhấn `F8` khi đang ở màn hình khác (HIS/LIS, Desktop) hoặc khi con trỏ đang nằm trong ô nhập liệu (`TextField`) của `bvdkkh-client` thì hộp thoại **Báo sự cố kỹ thuật IT** không hiện lên.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. `flutter_window.cpp` chưa đăng ký `RegisterHotKey` cho `VK_F8` và `Ctrl+Shift+H`, đồng thời gán nhầm `Ctrl+Alt+H` cho `toggle_privacy` thay vì mở form báo sự cố.
  2. `MethodChannel('bvdkkh/window')` trong `main.dart` chưa xử lý lệnh `open_support` và `RestoreFromTray` chỉ gọi `SetForegroundWindow` dễ bị Windows chặn khi cửa sổ khác đang giữ focus.
  3. `ClientHomePage` chỉ dùng `Shortcuts` + `Actions` lồng trong `Focus` nên mất tác dụng khi `TextField` giữ focus hoặc khi đang ở ngoài cửa sổ ứng dụng.
- **Giải pháp triệt để (Resolution)**:
  - `flutter_window.cpp` / `.h`: Đăng ký `RegisterHotKey` toàn cục với `MOD_NOREPEAT` cho `VK_F8`, `Ctrl+Alt+H`, `Ctrl+Shift+H`, gọi `OpenSupportDialog(hwnd)` (đưa cửa sổ lên foreground bằng `HWND_TOPMOST` -> `HWND_NOTOPMOST` + `BringWindowToTop` + `SetForegroundWindow` rồi `InvokeMethod("open_support")`), thêm mục menu khay hệ thống `"Báo sự cố CNTT (F8)"`, chuyển `toggle_privacy` sang `Ctrl+Alt+P`.
  - `main.dart` + `client_bloc.dart`: Thêm `ClientOpenSupportRequested` + `supportDialogRequestSeq` và lắng nghe `open_support` qua `MethodChannel('bvdkkh/window')`.
  - `client_home_page.dart`: Chuyển sang `StatefulWidget`, dùng `HardwareKeyboard.instance.addHandler` + `BlocListener` với cờ `_supportDialogOpen` chống mở trùng dialog.
  - `win7_ui.rs`: Thêm cờ `MOD_NOREPEAT` (`0x4000`) cho `HOTKEY_F8` trên Windows 7.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Phím tắt khẩn cấp toàn cục (`F8`, `Ctrl+Alt+H`, `Ctrl+Shift+H`) trên Windows **BẮT BUỘC** phải đăng ký qua Win32 `RegisterHotKey(..., MOD_NOREPEAT, ...)` ở tầng native runner và kết hợp `HardwareKeyboard.instance.addHandler` ở Flutter (không phụ thuộc `Focus`/`Shortcuts` cục bộ).


---

### 🔴 LỖI 32: Kết nối trực tiếp khi máy chủ offline bị `connection timed out`, quét LAN rớt thiết bị, và Windows Service Session 0 không capture/input được màn hình người dùng

- **Ngày ghi nhận**: 2026-12-21
- **Phạm vi ảnh hưởng**: `bvdkkh-core` (`bvdkkh-transport`, `bvdkkh-bridge`, `bvdkkh-capture`, `bvdkkh-input`, `bvdkkh-host`), `bvdkkh-client`.
- **Triệu chứng (Symptom)**:
  - Khi máy chủ trung tâm (`172.16.3.28`) chưa chạy (`Máy chủ: Chưa kết nối`), nhập IP nội bộ (ví dụ `10.0.2.250`) hoặc mã 9 số trên mạng LAN để điều khiển từ xa bị treo ở `"Đang thiết lập kênh E2EE tới 10.0.2.250"` rồi báo `connection timed out` dù cổng TCP `21129` thông.
  - Bấm `Quét LAN` không hiện thiết bị mặc dù các máy trong LAN đều trả lời UDP `21119`.
  - Khi `bvdkkh-host --service` chạy trong Session 0, DXGI/GDI trả `NoDisplays` và `SendInput` không tác động vào màn hình đăng nhập Session 1.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. **Deadlock click-to-accept**: Khi bấm `BẮT ĐẦU KẾT NỐI` không nhập mật khẩu (`credential: 'session-auth'`), `host_session.rs` chờ 30 giây người dùng bấm `Chấp nhận` (`register_pending_incoming`), nhưng `ClientBloc` phía máy đích không poll `localHostCmd('status')` sau lúc khởi động nên `IncomingSessionPanel` không bao giờ hiện ra, khiến phía điều khiển hết `CONNECT_TIMEOUT` (15s).
  2. **Lệch schema JSON quét LAN & broadcast đa NIC**: Rust `DiscoveredLanPeer` trả `device_code`, `hostname`, `ip`, `port`, trong khi `PeerDevice.fromApiJson` chỉ đọc `id`, `device_name`, `ip_address` làm mọi peer bị rỗng `id` và bị lọc bỏ; đồng thời `scan_lan_peers_on_port` chỉ gửi `255.255.255.255` nên dễ hụt subnet vật lý khi máy có nhiều card ảo (WSL/Hyper-V).
  3. **Cách ly Session 0 của Windows Service**: `bvdkkh-host --service` chạy thẳng `run_host_daemon` trong Session 0 thay vì supervise tiến trình `--host` trong Session console đang active (`WTSGetActiveConsoleSessionId` + `CreateProcessAsUserW` với `winsta0\default`), và `is_service_installed`/`is_service_running` gọi `sc.exe` mỗi lần query IPC.
- **Giải pháp triệt để (Resolution)**:
  - `bvdkkh-transport`: Bổ sung `directed_ipv4_broadcast_addrs()` (`GetIpAddrTable`) trong `lan_direct.rs` và `connect_direct_tcp_with_timeouts` (5s dial / 12s password / 35s click-accept) trong `relay_client.rs` + `session_slot.rs`.
  - `bvdkkh-capture` (`win_gdi.rs`) & `bvdkkh-input` (`win_input.rs`): Tự động gắn thread vào desktop nhập liệu hiện hành qua `OpenInputDesktop` + `SetThreadDesktop` khi capture/inject gặp Session/UAC/Winlogon.
  - `bvdkkh-host` (`service_win.rs`, `main.rs`): Thay `sc.exe` bằng Win32 SCM API (`OpenSCManagerW`/`QueryServiceStatus`), thêm `run_service_session_supervisor` (guard `u32::MAX` & `0`, debounce 1.5s, `CreateProcessAsUserW` + `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`).
  - `bvdkkh-client`: Sửa `PeerDevice.fromApiJson` đọc `device_code`/`hostname`/`ip`, bật poll `localHostCmd('status')` mỗi 1 giây trong `ClientBloc` khi `enableHostPolling` bật (tự động khôi phục cửa sổ khi có phiên chờ mới), và thêm nút `Nhập mật khẩu` ngay trên màn hình lỗi `RemoteFrameCanvas`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi tiến trình Windows Service (`Session 0`) cần capture màn hình hoặc inject input **BẮT BUỘC** phải tách tiến trình `--host` chạy trong phiên console active qua `WTSGetActiveConsoleSessionId` + `CreateProcessAsUserW` (kèm guard `u32::MAX` / `0` và Job Object).
  - Mọi luồng IPC trạng thái được poll định kỳ từ UI **TUYỆT ĐỐI KHÔNG** spawn `sc.exe` hay tiến trình con; phải dùng Win32 API trực tiếp.
  - Mọi DTO JSON giữa Rust FFI và Dart phải có unit test parse payload thật của Rust.


---

### 🔴 LỖI 33: Cài đặt hình nền bệnh viện bị mất tên máy và thiếu địa chỉ IP chính trên bản Clean-Room v2.0.0

- **Ngày ghi nhận**: 2026-12-22
- **Phạm vi ảnh hưởng**: `bvdkkh-core` (`bvdkkh-agent`, `bvdkkh-portable`, `bvdkkh-host`), `CaiDat/src/set_wallpaper.ps1`, `rustdesk-api-server-pro/bvdkkh_admin`.
- **Triệu chứng (Symptom)**:
  - Sau khi cài đặt bằng `BVDKKH-Remote-2.0.0.exe` hoặc chạy dịch vụ nền `bvdkkh-host`, hình nền máy tính vẫn có khung `TÊN MÁY: ___________` nhưng phần tên máy bị trống hoàn toàn.
  - Người dùng yêu cầu hiển thị đồng thời cả tên máy và địa chỉ IP chính trên hình nền theo định dạng `tên máy (ip)` (ví dụ `HA-CNTT-PC (10.0.2.251)`).
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. `bvdkkh-portable/src/installer.rs` chỉ copy thô tệp phôi `assets\hinh_nen.jpg` sang `C:\ProgramData\BVDKKH-Remote\wallpaper\wallpaper.jpg` rồi gọi `apply_windows_wallpaper(&dst)` mà không vẽ chữ, không đồng bộ `/api/wallpaper`, không tạo BMP 24-bpp cho Windows 7 và không gỡ khóa GPO cũ.
  2. `bvdkkh-agent/src/wallpaper.rs` chưa có bộ render GDI+ và chưa có logic lọc IP chính đa card mạng (máy Windows có `vEthernet (WSL)`, `Hyper-V Default Switch`, `169.254.x.x` APIPA dễ chọn nhầm IP ảo).
  3. `bvdkkh-host` chưa chạy đồng bộ hình nền khi khởi động hoặc khi đổi cấu hình, và chạy dưới token `LocalSystem` nên nếu gọi `SystemParametersInfoW` / ghi `HKCU` trực tiếp mà không mạo danh `WTSQueryUserToken` + `RegOpenCurrentUser` sẽ không tác động tới phiên người dùng đang đăng nhập.
  4. `CaiDat/src/set_wallpaper.ps1` chưa gắn IP chính và có lỗi `MaxWidth == 0` (tự động theo tên) làm co cỡ chữ về `11px`, đồng thời vẽ đè hình chữ nhật trắng lên đường kẻ.
- **Giải pháp triệt để (Resolution)**:
  - `bvdkkh-agent/src/wallpaper.rs`: Bổ sung `render_stamped_wallpaper` dùng Win32 GDI+ (`Win32_Graphics_GdiPlus`) vẽ nhãn `tên máy (ip)` từ phôi sạch `wallpaper_template.jpg` ra cả JPEG (quality 95) và BMP 24-bpp; bổ sung `detect_primary_ipv4` kết hợp UDP route probe + `GetAdaptersAddresses` lọc bỏ loopback, APIPA `169.254.x.x` và card ảo (`vEthernet`, `WSL`, `Hyper-V`, `VMware`, `Tailscale`, `Bluetooth`); bổ sung `apply_hospital_wallpaper_for_active_user` mạo danh user console qua `WTSQueryUserToken` + `ImpersonateLoggedOnUser` + `RegOpenCurrentUser` và chọn `.bmp` trên Win 7 / `.jpg` trên Win 10+.
  - `bvdkkh-portable/src/installer.rs`, `bvdkkh-host/src/main.rs` & `ipc.rs`: Gọi `sync_and_apply_hospital_wallpaper_*` khi cài đặt, khi khởi động daemon (kể cả lúc server offline, lặp lại mỗi 5 phút), và khi đổi `wallpaper_lock`/`wallpaper_update_on_startup` qua IPC.
  - `CaiDat/src/set_wallpaper.ps1` & `wallpaper_settings_card.dart`: Cập nhật định dạng `tên máy (ip)`, sửa lỗi `MaxWidth <= 0`, giữ nguyên phôi sạch `wallpaper_template.jpg`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **TUYỆT ĐỐI KHÔNG** copy trực tiếp phôi `hinh_nen.jpg` làm `wallpaper.jpg` mà bỏ qua bước vẽ nhãn; luôn tách riêng `wallpaper_template.jpg` (phôi sạch) và `wallpaper.jpg`/`wallpaper.bmp` (ảnh đã khắc chữ).
  - Luôn lọc bỏ card ảo (`vEthernet`, `WSL`, `Hyper-V`, `APIPA 169.254.x.x`) khi xác định IP chính để hiển thị cho người dùng/IT.
  - Khi tiến trình dịch vụ `LocalSystem` cập nhật hình nền hoặc registry người dùng, bắt buộc mạo danh user console hiện tại qua `WTSQueryUserToken` + `RegOpenCurrentUser`.


---

### 🔴 LỖI 34: Lộ bí mật cứng trong mã nguồn/tài liệu, xác thực yếu, cleartext HTTP/WS nội bộ, và thiếu kiểm tra toàn vẹn CI/CD & Installer

- **Ngày ghi nhận**: 2026-12-22
- **Phạm vi ảnh hưởng**: Toàn hệ thống (`rustdesk-api-server-pro`, `bvdkkh-core`, `bvdkkh-client`, `bvdkkh_admin`, `tools/auto-installer`, `CaiDat/`, `.github/workflows/`).
- **Triệu chứng (Symptom)**:
  - Mật khẩu quản trị, JWT signing key, Telegram bot token, mật khẩu SMB và salt tĩnh (`HOSPITAL_SECRET_SALT`, `ADMIN_MASTER_SECRET`) nằm trực tiếp trong file cấu hình, `.docx`, `Dockerfile` hoặc mã nguồn.
  - PIN kỹ thuật viên mặc định `'1234'` dùng để mở khóa UI; token lưu plaintext; kết nối nội bộ dùng `http://172.16.3.28:21114` / `ws://172.16.3.28:21128` hoặc tắt kiểm tra TLS (`ServerCertificateValidationCallback = { $true }`).
  - Bộ cài đặt và GitHub Actions chưa bắt buộc SHA-256 manifest / `--locked` / commit-SHA action pinning, và `generate_all_images.py` gửi sơ đồ IP nội bộ ra ngoài qua `kroki.io`.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Thiết kế ban đầu ưu tiên cài đặt nhanh trong mạng LAN nội bộ nên dùng fallback mặc định không an toàn (`auto_auth`, `http://`, PIN `'1234'`, dẫn xuất mật khẩu từ salt tĩnh).
  2. Thiếu hạ tầng Root CA nội bộ (`172.16.3.28`) nên client/script buộc phải bỏ qua TLS hoặc hạ cấp xuống HTTP/WS cleartext.
  3. Thiếu hàng rào kiểm tra toàn vẹn ở tầng cung ứng (`SHA256SUMS.txt`, Zip Slip guard, action SHA pinning, `--locked`).
- **Giải pháp triệt để (Resolution)**:
  - **Đợt 0**: Dọn sạch bí mật trong config, tài liệu `.md`/`.docx`/PNG và `scratch/`; lưu checklist xoay vòng mật khẩu/token server vào `.agents/memory/pending-secret-rotation.md`.
  - **Đợt 1**: Cứng hóa Go backend & Flutter WebAdmin (loại bỏ salt tĩnh, chuyển sang `/admin/devices/derive-password`, fail-closed auth/CORS/rate-limit, logout thu hồi token).
  - **Đợt 2**: Cứng hóa `bvdkkh-core` (X25519 `was_contributory()`, PBKDF2-HMAC-SHA256 có salt, reject plaintext E2EE, tách `host_relay_token`/`viewer_relay_token`, DPAPI + SDDL ACL, Zip Slip guard), `bvdkkh-client` (DPAPI + salted PIN hash, bỏ `'1234'`, lockout 5 lần, `isAllowedLauncherPath`), `tools/auto-installer` & `CaiDat/` (SHA-256 manifest verification, `ExtractZipSafe`, `HardenDirectoryAcl`, xóa `ServerCertificateValidationCallback`, escape Toast XML).
  - **Đợt 3**: Xây dựng toolkit Root CA nội bộ (`tools/internal-tls/`), Nginx TLS proxy (`docker/nginx-internal-tls.conf`, `docker-compose.tls.yaml`), chuyển mặc định sang `https://172.16.3.28` / `wss://172.16.3.28`, pin toàn bộ GitHub Actions theo commit SHA 40 ký tự + `--locked` + `cargo audit` + `govulncheck` + ký số release, và render Mermaid cục bộ không gọi `kroki.io`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **TUYỆT ĐỐI KHÔNG** commit mật khẩu, token, private key, salt tĩnh hoặc bí mật mặc định vào repo/tài liệu; không dùng `ServerCertificateValidationCallback = { $true }` hay `http://` ở production/LAN khi đã có Internal Root CA.
  - Mọi tệp cài đặt/cập nhật phải kiểm tra SHA-256 (constant-time) và chặn Zip Slip trước khi giải nén/thực thi.
  - Mọi GitHub Actions workflow phải pin action bằng commit SHA 40 ký tự, giới hạn `permissions: contents: read` ở top-level và dùng `--locked` cho Cargo.

---

### 🔴 LỖI 35: Cài đặt / nâng cấp báo lỗi `[SC] CreateService FAILED 1072: The specified service has been marked for deletion`

- **Ngày ghi nhận**: 2026-12-22
- **Phạm vi ảnh hưởng**: `bvdkkh-portable` (`installer.rs`) khi cài đặt đè / nâng cấp `BVDKKH-Remote-2.0.0.exe` trên máy đã cài `BVDKKH-Remote` Windows Service.
- **Triệu chứng (Symptom)**:
  - Khi chạy `Cài đặt vào máy` từ bản portable hoặc chạy installer nâng cấp, hộp thoại báo:
    `Không thể đăng ký Windows Service BVDKKH-Remote: [SC] CreateService FAILED 1072: The specified service has been marked for deletion.`
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Dịch vụ `BVDKKH-Remote` được cấu hình recovery `sc failure ... actions= restart/3000/restart/5000/restart/10000`.
  2. `stop_and_clean_services()` gọi `sc.exe stop BVDKKH-Remote` nhưng không tắt recovery trước và không chờ trạng thái `STOPPED`, rồi `kill_related_processes_and_wait()` gọi `taskkill /F /IM bvdkkh-host.exe` ngay sau đó — khiến Windows SCM hiểu là crash và tự khởi động lại service sau 3 giây giữa lúc đang cài đặt.
  3. `start_and_verify_service_45s()` lại gọi vô điều kiện `sc.exe delete BVDKKH-Remote` rồi `sc.exe create BVDKKH-Remote`. Xóa một service đang chạy hoặc đang bị giữ handle trong SCM sẽ đưa service vào trạng thái chờ xóa (`ERROR_SERVICE_MARKED_FOR_DELETION = 1072`), làm `sc create` thất bại.
- **Giải pháp triệt để (Resolution)**:
  - `bvdkkh-portable/src/installer.rs`:
    - Trước khi dừng service, tắt recovery (`sc failure BVDKKH-Remote reset= 0 actions= ""`), đặt `start= demand`, gửi `sc stop`, và chờ tới khi `sc query` báo `STOPPED` (hoặc `1060` chưa tồn tại) trước khi tiếp tục.
    - Bỏ `sc delete` trong quá trình cài đặt/nâng cấp: chuyển sang `ensure_service_registered()`, ưu tiên cập nhật tại chỗ bằng `sc config BVDKKH-Remote binPath= ... start= auto DisplayName= ...` khi service đã tồn tại; chỉ `sc create` khi chưa có (`1060`) hoặc xử lý thu hồi sau lỗi `1072`/`1073`, đồng thời trả thông báo hướng dẫn rõ nếu SCM vẫn bị khóa `1072` bởi `services.msc`/Task Manager.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - **TUYỆT ĐỐI KHÔNG** gọi `sc delete` rồi `sc create` trong luồng nâng cấp tại chỗ của Windows Service; luôn cập nhật tại chỗ bằng `sc config` và phải tắt `sc failure` recovery + chờ `STOPPED` trước khi `taskkill` tiến trình host.

---

### 🔴 LỖI 36: Kết nối trực tiếp IP nội bộ (`21129`) báo `io error: Không thể kết nối TCP tới ...:21129` dù đã nhập đúng mật khẩu

- **Ngày ghi nhận**: 2026-12-23
- **Phạm vi ảnh hưởng**: `bvdkkh-core` (`bvdkkh-agent`, `bvdkkh-portable`, `bvdkkh-host`), `bvdkkh-client`.
- **Triệu chứng (Symptom)**:
  - Nhập đúng mật khẩu máy đích (ví dụ `10.0.2.250`) nhưng màn hình điều khiển báo `io error: Không thể kết nối TCP tới 10.0.2.250:21129` kèm hai nút `Thử lại` và `Nhập mật khẩu`, khiến người dùng hiểu nhầm là sai mật khẩu.
  - Ping ICMP tới máy đích thông `<1ms` nhưng TCP `21129` và UDP `21119` bị timeout im lặng.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Trên máy trạm Windows không join Domain (workgroup), card Ethernet mặc định có thể bị đặt ở profile `Public`, trong khi `bvdkkh-portable/src/installer.rs` cấu hình rule Windows Firewall chỉ áp dụng cho `Domain | Private` (`SetProfiles(0x3)`), dẫn đến Firewall chặn im lặng cổng `21129` / `21119` trước khi bước xác thực mật khẩu kịp diễn ra.
  2. `HostSettings::default().allow_direct_lan` là `false` (fail-closed), nhưng `serve_direct_tcp_session` trong `bvdkkh-host/src/host_session.rs` ngắt socket thẳng không gửi `ControlMsg::AuthResult` khi từ chối `!allow_direct_lan` hoặc sai `ip_whitelist`; đồng thời `SecuritySettingsTab` (`settings_tabs_host.dart`) fallback nhầm `?? true`.
  3. `RemoteViewerPane` luôn truyền `onEnterPassword` cho `RemoteFrameCanvas` kể cả khi lỗi là timeout TCP hoặc từ chối chính sách LAN; và `ClientBloc._onConnectRequested` vẫn đính kèm `technician_unlocked: true` / `auto_auth: true` ngay cả khi người dùng nhập mật khẩu tường minh.
- **Giải pháp triệt để (Resolution)**:
  - `bvdkkh-agent/src/wallpaper.rs` + `bvdkkh-portable/src/installer.rs`: Giữ nguyên rule Firewall `Domain | Private` (`SetProfiles(0x3)`), bổ sung `hospital_ethernet_adapter_guids()` (chỉ chọn card Ethernet vật lý đang Up có IP `10.0.0.0/16` hoặc `172.16.0.0/12`) và `promote_hospital_lan_profiles_to_private()` dùng COM `INetworkListManager` in-process (không spawn PowerShell) để chuyển riêng card LAN bệnh viện từ `Public` sang `Private` khi cài đặt; đồng thời trong `configure_com_firewall` quét `IEnumVARIANT` gỡ bỏ các rule `NET_FW_ACTION_BLOCK` xung đột của `bvdkkh-host.exe` / `bvdkkh-client.exe` / `bvdkkh-remote.exe` trước khi tạo rule `Allow`.
  - `bvdkkh-host/src/host_session.rs`: Thêm `is_direct_lan_permitted()` cho phép dự phòng LAN nội bộ (`10.0.0.0/16`) khi máy chủ trung tâm offline (`!host_ready`, reset `host_ready = false` khi signaling rớt), giữ `allow_direct_lan = false` khi server online và vẫn bắt buộc `ip_whitelist` + E2EE + mật khẩu/xác nhận + VIP Lock; khi từ chối peer LAN thì đọc bỏ `AuthRequest` và trả `ControlMsg::AuthResult { success: false, error: ... }` tiếng Việt rõ ràng trước khi đóng kết nối.
  - `bvdkkh-client`: `ClientBloc` chỉ gắn `technician_unlocked`/`auto_auth` khi không nhập mật khẩu tường minh; `settings_tabs_host.dart` sửa fallback `allow_direct_lan` về `false`; `RemoteViewerPane` + `RemoteFrameCanvas` ẩn nút `Nhập mật khẩu` và hiển thị hướng dẫn kiểm tra Firewall/Private/Cài đặt Bảo mật khi gặp lỗi TCP hoặc chính sách LAN.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi bộ cài đặt tạo rule Firewall `Domain | Private` trên máy trạm workgroup **BẮT BUỘC** phải kiểm tra và chuyển riêng card Ethernet vật lý thuộc LAN bệnh viện từ `Public` sang `Private` qua COM `INetworkListManager` và dọn sạch rule `BLOCK` cũ của ứng dụng qua `INetFwPolicy2` in-process (tuyệt đối không mở rule cho `Public` và không gọi PowerShell).
  - Không bao giờ hiển thị nút `Nhập mật khẩu` trên lỗi dial TCP/chính sách mạng, không gửi kèm cờ `auto_auth`/`technician_unlocked` khi người dùng đã nhập mật khẩu tường minh, và phải build lại `dist\BVDKKH-Remote-2.0.0.exe` sau khi sửa code trước khi triển khai thử nghiệm.

---

### 🔴 LỖI 37: Thiếu icon của `BVĐKKH - Remote` trong Windows 11 **Cài đặt > Ứng dụng > Ứng dụng đã cài đặt** (và Control Panel)

- **Ngày ghi nhận**: 2026-12-23
- **Phạm vi ảnh hưởng**: `bvdkkh-portable` (`installer.rs`, `build.rs`, `progress_ui.rs`), `tools/auto-installer/Program.cs`, `CaiDat/src/create_shortcut.ps1`.
- **Triệu chứng (Symptom)**:
  - Trong **Cài đặt > Ứng dụng > Ứng dụng đã cài đặt** trên Windows 11, mục `BVĐKKH - Remote` (`2.0.0 | Bệnh viện Đa khoa Khánh Hòa`) hiển thị biểu tượng ứng dụng mặc định (cửa sổ xanh chung chung) thay vì logo bệnh viện và không hiển thị dung lượng ứng dụng.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. `register_registry_entries()` trong `bvdkkh-portable/src/installer.rs` tạo khóa `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\BVDKKH-Remote` nhưng **không ghi giá trị `DisplayIcon`** (cũng thiếu `EstimatedSize`, `NoModify`, `NoRepair`) và bỏ qua tham số `_main_gui`.
  2. `RegisterSystemInstallation()` trong `tools/auto-installer/Program.cs` chỉ ghi khóa `Run` mà chưa tạo khóa `Uninstall\BVDKKH-Remote` kèm `DisplayIcon` trên luồng dự phòng.
  3. `bvdkkh-portable/build.rs` chưa loại bỏ tiền tố `\\?\` từ `canonicalize()`, thiếu `rerun-if-changed` cho `icon.ico`, và thiếu khối `VERSIONINFO` khiến `BVDKKH-Remote.exe` trống `ProductName`/`FileVersion`/`CompanyName`; đồng thời `progress_ui.rs` chưa nạp `hIcon` nhúng `#1` và `CaiDat/src/create_shortcut.ps1` còn trỏ thư mục cũ `'BVĐKKH - Remote'`.
- **Giải pháp triệt để (Resolution)**:
  - `bvdkkh-portable/src/installer.rs`: Thêm `resolve_uninstall_display_icon()` (ưu tiên đường dẫn `assets\icon.ico` **không bọc ngoặc kép**, dự phòng `<main_gui>,0` không bọc ngoặc kép) và `compute_directory_size_kb()`; ghi đầy đủ `DisplayIcon`, `EstimatedSize`, `NoModify=1`, `NoRepair=1`, `WindowsInstaller=0`, `DisplayVersion=env!("CARGO_PKG_VERSION")`; dọn khóa Uninstall cũ (`BVĐKKH - Remote`, `BVDKKH - Remote`) và xóa khóa Uninstall/Run/shortcut khi `--uninstall` kèm `SHChangeNotify`.
  - `bvdkkh-portable/build.rs` & `progress_ui.rs`: Bổ sung `rerun-if-changed`, strip `\\?\`, nhúng `VERSIONINFO` UTF-8 (`/c65001`) cho `BVDKKH-Remote.exe`, và gán `hIcon` từ resource `#1` cho cửa sổ tiến trình `--install-ui`.
  - `tools/auto-installer/Program.cs` & `tests/AutoInstallerTests.cs`: Bổ sung `ResolveDisplayIcon()`, `ComputeDirectorySizeKb()`, cập nhật `RegisterSystemInstallation()` ghi đủ khóa `Uninstall\BVDKKH-Remote` trên 64-bit/32-bit registry view, xóa khóa cũ, và thêm unit test #10.
  - `CaiDat/src/create_shortcut.ps1`: Chuẩn hóa thư mục cài đặt về `'BVDKKH-Remote'`.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi trình cài đặt ghi khóa `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\<App>` **BẮT BUỘC** phải ghi `DisplayIcon` dạng **đường dẫn không bọc ngoặc kép** (ưu tiên `assets\icon.ico` hoặc `<exe>,0`) cùng `EstimatedSize`, `NoModify`, `NoRepair`, và gọi `SHChangeNotify(SHCNE_ASSOCCHANGED)` sau khi đăng ký/gỡ cài đặt.
  - Trong `build.rs` trên Windows, luôn strip tiền tố `\\?\` từ `canonicalize()` và nhúng đầy đủ `VERSIONINFO` UTF-8 bên cạnh icon resource `#1`.

---

### 🔴 LỖI 38: WebAdmin báo "Không có quyền điều khiển / Không thể khởi tạo phiên kết nối từ máy chủ" dù tài khoản có đầy đủ quyền

- **Ngày ghi nhận**: 2026-12-31
- **Phạm vi ảnh hưởng**: `apps/web_admin` (`device_repository.dart`, `connect_option_dialog.dart`, `quick_connect_dialog.dart`, `floating_session_manager.dart`), `services/workspace_server` (`workspace_remote.rs`, `lib.rs`).
- **Triệu chứng (Symptom)**:
  - Trên WebAdmin, tài khoản Admin/KTV bấm kết nối điều khiển thiết bị bị hiện 2 toast lỗi đỏ chồng nhau:
    - Tiêu đề: `Không có quyền điều khiển`
    - Nội dung: `Không thể khởi tạo phiên kết nối từ máy chủ`
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. `DeviceRepository.requestSessionToken` trong WebAdmin vẫn gọi endpoint cũ `POST /api/remote/session-token` với body phẳng kiểu Go server cũ (`{"target_device_code": ..., "mode": "desktop"|"file_transfer"}`).
  2. `workspace_server::modules::workspace_remote::issue_remote_session_token` yêu cầu schema `RemoteSessionRequest` (`{"target": {"kind": "device_code", "device_code": ...}, "mode": "desktop"|"file"|"view_only"}`), khiến Axum từ chối bằng HTTP 422 (`missing field 'target'`).
  3. `DeviceRepository.requestSessionToken` đọc sai field phản hồi (`session_token`, `is_vip`, `expires_at`, `endpoints`) thay vì `RemoteSessionIssuedResponse` (`relay_token`, `is_vip_target`, `expires_in_seconds`, `relay_ws_url`, `device_password`), và không unwrap được JSON lỗi lồng `{"error": {"code": ..., "message": ...}}` của `AppError`.
  4. `ConnectOptionDialog` và `QuickConnectDialog` luôn hiển thị tiêu đề `'Không có quyền điều khiển'` cho mọi lỗi (kể cả 422/404/500), nuốt ngoại lệ fail-open ở `catch (_) {}`, và gọi `requestSessionToken` 2 lần (một lần ở dialog, một lần nữa ở `FloatingSessionManager.openSession`).
- **Giải pháp triệt để (Resolution)**:
  - `apps/web_admin/lib/features/devices/data/repositories/device_repository.dart`: Gọi `POST /api/v1/remote/session-token` với `{"target": {"kind": "device_code", "device_code": cleanId}, "mode": normalizedMode}` (`file_transfer` → `file`); đọc `relay_token` (fallback `session_token`), `is_vip_target`, `expires_in_seconds`, `relay_ws_url`, `device_password`; unwrap `body['error']['message']` và trả fallback đúng theo status code (`403`, `401`, `404`, mặc định).
  - `apps/web_admin/lib/features/remote/data/services/floating_session_manager.dart`, `connect_option_dialog.dart`, `quick_connect_dialog.dart`: Truyền `preIssuedToken` để tránh cấp trùng 2 phiên; thay `catch (_) {}` bằng xử lý fail-closed; phân biệt tiêu đề lỗi theo `status_code` (`403` / `401` / lỗi khởi tạo).
  - `services/workspace_server/src/modules/workspace_remote.rs` & `src/lib.rs`: Chuẩn hóa `file_transfer` → `file` trong `validate_mode`; tách `issue_remote_session_token_inner` dùng chung và thêm `issue_remote_session_token_compat` cho route cũ `/api/remote/session-token` (chấp nhận cả payload canonical lẫn legacy flat, trả kèm alias `session_token`/`is_vip`/`auto_auth_allowed`/`endpoints`, vẫn giữ nguyên kiểm tra fail-closed RBAC + VIP + Ed25519 + audit log).
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Khi migrate API từ Go server sang Rust `workspace_server`, **BẮT BUỘC** đồng bộ song song contract request/response (`target.kind/device_code`, `relay_token`, `AppError` envelope `error.message`) trên tất cả client (WebAdmin + Flutter Client) kèm unit/integration test âm tính (403, 404, thiếu token).
  - Không bao giờ gắn cứng tiêu đề `'Không có quyền điều khiển'` cho lỗi không phải HTTP 403 và không bao giờ nuốt exception kiểm tra quyền bằng `catch (_) {}` (fail-open).

---

### 🔴 LỖI 39: Client liên tục báo cập nhật dù đã cài bản mới từ `/install` và thanh trạng thái hiển thị `v0.1.0`

- **Ngày ghi nhận**: 2027-01-01
- **Phạm vi ảnh hưởng**: `.github/workflows/release.yml`, `packaging/windows/package-release.ps1`, `Cargo.toml`, `crates/workspace_host/build.rs`, `apps/client`, `apps/web_admin`, `tools/auto-installer`.
- **Triệu chứng (Symptom)**:
  - Sau khi cài bản mới nhất từ `https://10.0.2.209/install` hoặc cập nhật ZIP trong ứng dụng, khoảng 15 giây sau mỗi lần mở ứng dụng vẫn báo có bản cập nhật mới (`v1.0.1`).
  - Thanh chân trang (footer) màn hình Remote hiển thị `BVDKKH Workspace v0.1.0 · Mạng nội bộ LAN (Air-Gapped)`.
  - Thuộc tính `FileVersion` / `ProductVersion` của `workspace-host.exe` để trống.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. `.github/workflows/release.yml` truyền `-Version $ver -BuildNumber "${{ github.run_number }}"` cho `package-release.ps1` (tạo `latest.json` với `version: "1.0.1", build_number: 3`), nhưng lại gọi `flutter build windows --release` và `flutter build apk --release` **không truyền** `--build-name`, `--build-number`, `--dart-define=APP_VERSION=...`, `--dart-define=APP_BUILD_NUMBER=...`. Nhị phân `BVDKKH-Workspace.exe` giữ mặc định `1.0.1+1`, khiến `AppUpdaterService.checkForUpdate()` luôn đánh giá `1.0.1+3 > 1.0.1+1` → vòng lặp cập nhật vô hạn.
  2. `Cargo.toml` gốc vẫn giữ `[workspace.package] version = "0.1.0"`. Toàn bộ Rust crate kế thừa `version.workspace = true`, nên `workspace-host.exe` báo `version: "0.1.0"` qua IPC; `_StitchFooterBar` hiển thị `hostStatus.version` nên in ra `v0.1.0`, đồng thời trình tự cập nhật của `workspace-host` luôn thấy `"0.1.0" < "1.0.1"`.
  3. `crates/workspace_host/build.rs` trỏ sai đường dẫn icon `../../../CaiDat/src/icon.ico` (không tồn tại) và `return` sớm trước khi nhúng `VERSIONINFO`, khiến `workspace-host.exe` mất toàn bộ thông tin phiên bản Windows.
  4. `tools/auto-installer/Program.cs` gắn cứng `"1.0.0"` cho tiêu đề form, thông báo hoàn tất và Registry `DisplayVersion`.
- **Giải pháp triệt để (Resolution)**:
  - Đồng bộ phiên bản lên `1.0.2` tại `Cargo.toml`, `Cargo.lock`, `apps/client/pubspec.yaml`, `apps/web_admin/pubspec.yaml`, `app_build_info.dart`, `auth_repository.dart`, `rust_core_service.dart`, và `tools/auto-installer/app.manifest`.
  - `crates/workspace_host/build.rs`: Trỏ icon về `../../tools/auto-installer/icon.ico` và **luôn nhúng `VERSIONINFO`** kể cả khi thiếu icon; theo dõi `Cargo.toml` và `../../Cargo.toml` qua `rerun-if-changed`.
  - `remote_workspace_screen.dart`: `_StitchFooterBar` hiển thị `AppBuildInfo.version` của client (trong khi sidebar vẫn hiển thị phiên bản dịch vụ host thực tế `status.version`).
  - `.github/workflows/release.yml`: Kiểm tra fail-closed tag Git khớp `Cargo.toml` và `pubspec.yaml`, truyền đầy đủ `--build-name`, `--build-number`, `--dart-define=APP_VERSION`, `--dart-define=APP_BUILD_NUMBER` cho Flutter Windows, Android và `APP_VERSION` cho WebAdmin.
  - `packaging/windows/package-release.ps1`: Kiểm tra fail-closed `ProductVersion` của `BVDKKH-Workspace.exe` (`$Version+$BuildNumber`) và `workspace-host.exe` (`$Version`) trước khi đóng gói ZIP/`latest.json`.
  - `tools/auto-installer/Program.cs`: Thêm `ExtractManifestVersion()` đọc phiên bản từ `latest.json` (fallback `DefaultAppVersion = "1.0.2"`) cho Registry `DisplayVersion` và thông báo hoàn tất.
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi pipeline phát hành Flutter **BẮT BUỘC** truyền đồng bộ `--build-name`, `--build-number`, `--dart-define=APP_VERSION`, `--dart-define=APP_BUILD_NUMBER` khớp chính xác với tham số đóng gói `latest.json`.
  - Khi nâng phiên bản phát hành, bắt buộc cập nhật đồng bộ `Cargo.toml` (`[workspace.package] version`), `Cargo.lock`, `apps/client/pubspec.yaml`, `apps/web_admin/pubspec.yaml`, `app_build_info.dart` và `tools/auto-installer`; script đóng gói phải fail-closed nếu `ProductVersion` nhị phân lệch với manifest.

---

### 🔴 LỖI 40: `BVDKKH-Workspace.exe` mở lên bị crash tắt ngay trên Windows 10 (MSVC 14.52 `constexpr std::mutex` ABI break + thiếu DLL VC++ CRT app-local) và crash khi thoát (`flutter_windows.dll+0x1551f`)

- **Ngày ghi nhận**: 2027-01-01
- **Phạm vi ảnh hưởng**: `apps/client/windows/CMakeLists.txt`, `packaging/windows/package-release.ps1`, `apps/client/windows/runner/flutter_window.cpp`, `apps/client/windows/runner/main.cpp`.
- **Triệu chứng (Symptom)**:
  - Trên máy trạm Windows 10 (không có VC++ Redistributable 14.40+ / 2026), mở `BVDKKH-Workspace.exe` bị văng/crash tắt ngay lập tức.
  - Event Viewer ghi nhận crash khi thoát/cập nhật: `Faulting module name: flutter_windows.dll`, `Exception code: 0xc0000005` / `0xc000041d`, `Fault offset: 0x000000000001551f`.
- **Nguyên nhân gốc rễ (Root Cause)**:
  1. Runner CI `windows-latest` (`windows-2025-vs2026`) biên dịch bằng **MSVC Linker `14.52`**. Các plugin C++ (`audioplayers_windows_plugin.dll`, `flutter_webrtc_plugin.dll`, `livekit_client_plugin.dll`, `record_windows_plugin.dll`, `flutter_local_notifications_windows.dll`) nhập `_Mtx_lock` từ `MSVCP140.dll` **mà không có `_Mtx_init_in_situ`** (thay đổi ABI `constexpr std::mutex` từ MSVC 14.40+), và toàn bộ plugin nhập `__CxxFrameHandler4` từ `VCRUNTIME140_1.dll`.
  2. Gói `bvdkkh-workspace-win10-x64.zip` không đóng gói kèm bộ DLL runtime VC++ (`msvcp140*.dll`, `vcruntime140*.dll`, `concrt140.dll`). Trên Windows 10 thiếu `VCRUNTIME140_1.dll` hoặc có `System32\msvcp140.dll < 14.40`, tiến trình văng ngay khi `RegisterPlugins()` nạp plugin.
  3. Trong `flutter_window.cpp`, `quitApplication` và `kIdTrayExit` gọi `::DestroyWindow(hwnd)` đồng bộ ngay bên trong callback MethodChannel/`WM_COMMAND`, phá hủy `flutter_controller_` trong khi `flutter_windows.dll` chưa unwind xong stack.
- **Giải pháp triệt để (Resolution)**:
  - `apps/client/windows/CMakeLists.txt`: Thêm `_DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR` toàn cục và trong `APPLY_STANDARD_SETTINGS` (giữ ABI `std::mutex` tương thích ngược `msvcp140.dll` cũ), đồng thời bật `InstallRequiredSystemLibraries` để đóng gói app-local DLL VC++ CRT x64.
  - `packaging/windows/package-release.ps1`: Tự động bổ sung x64 `Microsoft.VC14*.CRT` từ `vswhere.exe` nếu thiếu và **fail-closed** nếu thiếu `msvcp140.dll`, `vcruntime140.dll`, hoặc `vcruntime140_1.dll`.
  - `apps/client/windows/runner/flutter_window.cpp`: Chuyển `::DestroyWindow(hwnd)` sang `::PostMessageW(hwnd, WM_CLOSE, 0, 0)` ở cả `quitApplication` lẫn `kIdTrayExit`, và kiểm tra null cho `flutter_controller_` ở `WM_FONTCHANGE`.
  - `apps/client/windows/runner/main.cpp`: Đăng ký `SetUnhandledExceptionFilter` ghi log ngoại lệ (`%LOCALAPPDATA%\BVDKKH-Workspace-crash.log`).
- **Quy tắc phòng ngừa (Prevention Rule)**:
  - Mọi bản build Flutter Windows phát hành trên máy trạm bệnh viện **BẮT BUỘC** đặt `_DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR` và đóng gói app-local `msvcp140.dll`, `vcruntime140.dll`, `vcruntime140_1.dll` (kiểm tra fail-closed trong script đóng gói).
  - Không bao giờ gọi `::DestroyWindow(hwnd)` đồng bộ bên trong MethodChannel handler của Flutter Windows; luôn gửi `::PostMessageW(hwnd, WM_CLOSE, 0, 0)`.
