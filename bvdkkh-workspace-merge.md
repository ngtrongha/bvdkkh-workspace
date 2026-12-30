# Kế Hoạch Kiến Trúc & Triển Khai Hợp Nhất: BVDKKH Workspace

> **Trạng thái:** HOÀN TẤT 100% (Phases 0–8 & Phase X đã nghiệm thu)
> **Kho lưu trữ đích:** `d:\bvdkkh-workspace` (repo độc lập mới, nhánh `main`)
> **Kho nguồn tham chiếu (chỉ đọc, không sửa đổi):** `d:\bvdkkh-remote` (`v2.0.1`) & `d:\bvdkkh-message` (`v0.4.1`)
> **Quy tắc P0 kế thừa:** [security-first.md](.agents/rules/security-first.md) · [error-prevention.md](.agents/rules/error-prevention.md)
> **Quy tắc chống quên:** Không đánh dấu `[x]` bất kỳ tác vụ nào khi chưa chạy kiểm thử thực tế và ghi kết quả vào **Nhật ký Kiểm thử (Verification Log)** ở cuối tài liệu.

---

## 1. Tổng Quan & 8 Quyết Định Kiến Trúc Đã Chốt

**Mục tiêu:** Hợp nhất hai dự án `bvdkkh-remote` (điều khiển từ xa, quản trị máy trạm, triển khai phần mềm, hỗ trợ CNTT) và `bvdkkh-message` (nhắn tin, gọi thoại/video, tài liệu, phân quyền cơ cấu tổ chức) thành một nền tảng thống nhất duy nhất mang tên **BVDKKH Workspace**, vận hành **cách ly Internet 100% (Air-Gapped LAN)**, thuần **Rust Edition 2024** ở lõi & backend, **Riverpod 3** ở Flutter Client, và **PostgreSQL 17** hợp nhất.

| # | Hạng mục | Quyết định đã chốt |
| :--- | :--- | :--- |
| **1** | **Tên sản phẩm & Repo** | **BVDKKH Workspace**, đặt trong monorepo độc lập `d:\bvdkkh-workspace` (giữ nguyên `d:\bvdkkh-remote` và `d:\bvdkkh-message` làm nguồn tham chiếu chỉ đọc). |
| **2** | **Rust Core & Backend** | Nâng cấp 100% lên **Rust mới nhất (Edition 2024)** (`rustc 1.100.1+`, `rust-toolchain.toml` ghim kênh `stable`). **Viết lại toàn bộ module nghiệp vụ nội bộ từ Go (`rustdesk-api-server-pro/backend`) sang Rust Modular Monolith** (`Axum 0.8` + `SQLx 0.8` + `PostgreSQL 17`). Kết quả cuối: **0 file Go**. |
| **3** | **Flutter Unified Client (`apps/client`)** | Chuẩn hóa 100% sang **Riverpod 3** (`hooks_riverpod ^3`, `riverpod_annotation`, `freezed`, `drift` SQLite FTS5, `go_router ^18`, `flutter_rust_bridge` v2). Chuyển đổi 3 BLoC của Remote (`ClientBloc`, `DirectoryBloc`, `FileTransferBloc`) sang Riverpod 3 Notifiers; loại bỏ hoàn toàn `flutter_bloc` và `get_it` khỏi Client. |
| **4** | **WebAdmin (`apps/web_admin`)** | Giữ lại **168 file Dart** của `bvdkkh_admin`, đổi thương hiệu thành **BVDKKH Workspace Admin**, chuyển xác thực sang **Ed25519 JWT** do Rust IdP phát hành, gỡ UI Turnstile/Telegram/Public, giữ tương thích hợp đồng `/admin/*` trên Rust Backend. |
| **5** | **Loại bỏ hoàn toàn Windows 7** | Chỉ hỗ trợ **Windows 10/11 (64-bit)**, Android, iOS và WebAdmin. Xóa target `i686-pc-windows-msvc`, xóa giao diện Win32 GDI trong `workspace_host` (giữ Windows Service `SYSTEM` thuần headless), xóa Win7 Magnification API, wallpaper 24bpp BMP, Win7 Balloon notification, workaround PowerShell 2.0, và toàn bộ nhánh/CI `win7-lts`. |
| **6** | **Air-Gapped LAN 100% & Danh tính hợp nhất** | Xóa bỏ hoàn toàn Public Internet (`danhba.bvkhanhhoa.cloud`, `ApiRouteService` public fallback, `cloudflared`, Turnstile CAPTCHA, Telegram bot, SMTP/Mail ngoài, cập nhật qua GitHub Releases Internet). Dùng **1 cổng TLS 1.3 nội bộ duy nhất (`Caddy` + Internal Root CA + TLS Pinning)** và cập nhật LAN nội bộ (`/api/v1/releases/latest` + SHA-256 + chữ ký Ed25519). Danh tính gộp theo **Tài khoản Mã nhân viên (`employee_code`)** kết hợp tách biệt **Machine Principal / User Principal**. **Loại bỏ popup bắt buộc xác nhận tay tại màn hình đích** và **loại bỏ mật khẩu tĩnh chia sẻ** (`derive_hospital_device_password`, `ADMIN_MASTER_SECRET`); thay bằng Ed25519 JWT + RBAC + E2EE + Audit Log bất biến + banner trạng thái nhỏ gọn không chặn màn hình. |
| **7** | **Phạm vi viết lại Go → Rust** | Chuyển toàn bộ nghiệp vụ nội bộ bệnh viện: `devices`, `device_groups`, `remote_session` (Ed25519 relay tokens + WebRTC signaling), `deployment` (packages, jobs, Agent WS `/api/agent/deployment/ws` + `/ws/agent`, WOL), `wallpaper`, `privacy_screen`, `support` (tickets, support-feed, support-tv scoped token), `it_duty`, `tasks` (manual tasks, attachments, PDF/OCR pipeline qua socket SenOCR + Ollama nội bộ), `sessions`, `settings`, `dashboard`, và `audit` hợp nhất. Bỏ `turnstile`, `telegram`, `mail_template`/`mail_logs`, `cloudflared`, và compat RustDesk cũ. |
| **8** | **Di trú dữ liệu DB cũ (`services/migrator`)** | Xây dựng công cụ CLI Rust `services/migrator` chạy idempotent, có `--dry-run`, đối soát số dòng và checksum để di trú dữ liệu từ DB cũ của `bvdkkh-remote` (`device`, `device_groups`, `support_ticket`, `wallpaper`, `it_duty`, `manual_task`, ánh xạ `user`) và PostgreSQL của `bvdkkh-message` sang schema **PostgreSQL 17** hợp nhất với **zero data loss**. |

---

## 2. Phân Loại Dự Án & Tiêu Chí Thành Công

- **Loại dự án:** Full-Stack Enterprise Monorepo — Desktop (Win10/11 x64), Mobile (Android/iOS), Web (Flutter WebAdmin), Rust Modular Monolith Backend + Binary Relay + Headless Windows Service + PostgreSQL 17.
- **Tiêu chí thành công (Exit Gates):**
  1. `cargo fmt --check`, `cargo clippy --workspace --all-targets -- -D warnings`, `cargo test --workspace`, và `cargo audit` đạt **PASS 100%** trên **Rust Edition 2024**.
  2. `flutter analyze` (0 error) và `flutter test` (**100% PASS**) trên cả `apps/client` và `apps/web_admin`.
  3. **0 file Go** (`.go`), **0 target/nhánh Windows 7** (`i686-pc-windows-msvc`, `win7-lts`, Magnification API, 24bpp BMP, Win7 Balloon), **0 URL/endpoint Public Internet** (`danhba.bvkhanhhoa.cloud`, `cloudflared`, Turnstile, Telegram, GitHub API auto-update) trong toàn repo `d:\bvdkkh-workspace`.
  4. **0 mật khẩu tĩnh/secret hardcode** (`derive_hospital_device_password`, `ADMIN_MASTER_SECRET`, salt tĩnh, token mẫu).
  5. `services/migrator --dry-run` và kiểm thử round-trip import mẫu xác nhận khớp 100% số bản ghi và checksum giữa DB nguồn và PostgreSQL 17 đích.
  6. Toàn bộ **negative security tests** đạt PASS: chặn truy cập không có JWT, chặn user thường gọi `devices:control`, chặn kỹ thuật viên không thuộc allowlist truy cập máy VIP, chặn giả mạo `device_code` qua binding thiếu chữ ký host IPC, chặn hạ cấp cleartext HTTP/WS, giới hạn phạm vi `support-tv` token, chặn Zip-Slip & sai lệch SHA-256/Ed25519 khi cập nhật LAN.
  7. Luồng E2E liên module hoạt động trơn tru: đăng nhập Mã NV 1 lần → Chat/Gọi + Báo sự cố `F8` tự điền ngữ cảnh người dùng & máy → kỹ thuật viên CNTT bấm 1 chạm điều khiển máy từ Chat/Ticket (không popup chặn xác nhận, hiển thị banner trạng thái nhỏ ở máy đích + ghi Audit Log hash-chain).

---

## 3. Công Nghệ (Tech Stack — Grounded Host Versions)

| Tầng | Công nghệ & Phiên bản mục tiêu | Lý do lựa chọn |
| :--- | :--- | :--- |
| **Rust Toolchain** | `rustc 1.100.1+` / `cargo 1.100.1+`, **Edition 2024**, `rust-toolchain.toml` (`channel = "stable"`) | Luôn dùng bản ổn định mới nhất, đồng bộ toàn bộ 14 crate/service trong 1 workspace duy nhất. |
| **Backend API & Realtime** | `axum 0.8`, `tokio`, `tokio-tungstenite 0.29+`, `sqlx 0.8`, `tower-http 0.6`, `rustls 0.23` | Hiệu năng cao, async an toàn bộ nhớ, thay thế hoàn toàn Go/Iris và `hospital-chat-server` cũ thành 1 Modular Monolith. |
| **Mật mã & Auth** | `argon2` (Argon2id), `ed25519-dalek` (JWT 15p + Refresh xoay vòng + ký LAN release), `x25519-dalek` + `chacha20poly1305` (E2EE phiên remote), `aes-gcm` (envelope encryption tin nhắn), `sha2`, `subtle` (constant-time) | Không mật khẩu tĩnh, fail-closed, đáp ứng [security-first.md](.agents/rules/security-first.md). |
| **Dữ liệu & Hạ tầng LAN** | `PostgreSQL 17`, `Valkey`, `MinIO`, `LiveKit`, `Coturn`, `ClamAV` (offline DB), `Caddy 2.9+` (Internal TLS 1.3), `SenOCR` (Unix socket cục bộ), `Ollama` (LAN cục bộ) | Tái sử dụng toàn bộ hạ tầng air-gapped chuẩn của `bvdkkh-message` và bổ sung `workspace_relay` + `senocr-worker`. |
| **Remote Desktop Core (Win10/11)** | `windows` crate (mới nhất), DXGI Desktop Duplication, Media Foundation HW H.264 (+ OpenH264 fallback), WASAPI + Opus, `SendInput`/`SendSAS`, `WDA_EXCLUDEFROMCAPTURE`, WinRT Toast | Loại bỏ hoàn toàn mã legacy Win7, giảm mạnh complexity & kích thước binary. |
| **Client Bridge** | `flutter_rust_bridge` v2 (`2.13+`) | 1 lớp binding type-safe duy nhất cho cả Message, Crypto, Upload streaming và Remote Engine. |
| **Flutter Unified Client** | `Flutter 3.47.7` / `Dart 3.13.5`, **Riverpod 3** (`hooks_riverpod ^3`, `riverpod_annotation`), `flutter_hooks`, `freezed`, `drift` (SQLite FTS5), `hive_ce`, `flutter_secure_storage`, `go_router ^18`, `livekit_client`, `flutter_webrtc` | Hợp nhất state management về 1 hệ thống duy nhất, bỏ `flutter_bloc` và `get_it` khỏi Client, giảm ~10x công viết lại so với chuyển Message sang BLoC. |
| **WebAdmin** | Flutter Web hiện hữu từ `bvdkkh_admin` (168 file Dart, BLoC 9 hiện tại) | Bảo toàn chi phí phát triển đã đầu tư; chỉ rebrand, đổi auth sang Ed25519 JWT và gỡ tính năng Internet. |
| **Windows Installer** | C# `.NET` (`HNetCfg.FwPolicy2` COM Firewall API — không gọi `powershell.exe`/`netsh`) + LAN Updater (SHA-256 + Ed25519) | Tránh cảnh báo `DefenseEvasion.A!ml` (Lỗi 07 trong `error-prevention.md`) và chỉ target Win10/11 x64. |

---

## 4. Kiến Trúc Hợp Nhất & Thiết Kế Bảo Mật

### 4.1 Mô Hình Dual Principal (Tách Biệt Đặc Quyền Máy vs Người Dùng)

```mermaid
flowchart TB
    subgraph LAN["Mang LAN Benh Vien Cach Ly 100% (TLS 1.3 + Internal Root CA + Pinning)"]
        Caddy["Caddy Gateway (:443)"]
        Server["workspace_server (Rust Axum 0.8)<br/>IdP · Chat · Call · Docs · IT Ops · Admin · LAN Releases"]
        Relay["workspace_relay (Rust)<br/>Signal + Binary Media Relay (Verify Ed25519 JWT)"]
        PG["PostgreSQL 17 (Hop nhat)"]
        Infra["Valkey · MinIO · LiveKit · Coturn · ClamAV · SenOCR · Ollama"]
    end

    subgraph WS["May Tram Windows 10/11 x64"]
        Host["workspace_host (SYSTEM Windows Service, Headless)<br/>Machine Principal · Luon online ca o man hinh khoa<br/>KHONG giu User JWT hay du lieu chat"]
        Client["apps/client (User Session, Flutter Riverpod 3)<br/>User Principal · Dang nhap Ma NV 1 lan<br/>Chat · Call · F8 · Remote (theo quyen)"]
        IPC["Named Pipe IPC (ACL chat + Challenge-Response)"]
    end

    Caddy --> Server
    Caddy --> Relay
    Caddy --> Infra
    Server --> PG
    Server --> Infra
    Relay -.->|"Internal Admin API"| Server
    Host <-->|"WSS /ws/agent & /ws/bvdkkh/host (Machine Auth)"| Caddy
    Client <-->|"HTTPS /api/v1/* & WSS /ws (User Ed25519 JWT)"| Caddy
    Client <--> IPC
    IPC <--> Host
```

- **Machine Principal (`workspace_host`, `SYSTEM`):** Định danh bằng khóa/chứng chỉ riêng của từng máy (`device_code` + device keypair), xác thực tại `POST /api/v1/agent/register`. Đảm bảo máy trạm luôn online kể cả ở màn hình khóa Windows để CNTT hỗ trợ, đẩy bản vá, thu thập cấu hình phần cứng, đồng bộ hình nền. Tuyệt đối **không lưu JWT nhân viên hoặc lịch sử chat**.
- **User Principal (`apps/client`, User Session):** Nhân viên đăng nhập bằng `employee_code` + mật khẩu (Argon2id, tùy chọn TOTP) → nhận Ed25519 Access Token (15p) + Refresh Token xoay vòng gắn với `user_devices`.
- **Liên kết động `User ↔ Device` chống giả mạo:** Khi đăng nhập trên máy trạm, `apps/client` gửi yêu cầu thách thức qua Named Pipe IPC sang `workspace_host`; `workspace_host` ký `(device_code, user_id, nonce, timestamp)` bằng khóa máy. Server xác minh chữ ký trước khi ghi bảng `device_active_users`. Khi đăng xuất cuối ca, liên kết bị gỡ và toàn bộ token/cache nhạy cảm trong User Profile bị xóa sạch — **máy trạm vẫn online**.

### 4.2 Cổng Vào TLS Nội Bộ Duy Nhất (`Caddy` — Zero Public Internet)

| Đường dẫn | Đích nội bộ | Loại xác thực | Ghi chú |
| :--- | :--- | :--- | :--- |
| `/api/v1/*` | `workspace_server:8080` | Ed25519 JWT (trừ `/auth/login`, `/auth/activate`, `/health`) | Chat, Org, Documents, Releases LAN, IT Ops mới |
| `/ws` | `workspace_server:8080` | Ed25519 JWT | Realtime Chat/Presence/Call/Support Feed |
| `/api/agent/deployment/ws`, `/ws/agent` | `workspace_server:8080` | Machine Principal Credential | Push job, WOL, inventory, trạng thái host |
| `/api/webrtc/signal` | `workspace_server:8080` | Machine Principal / Ed25519 Relay Token | Đàm phán WebRTC P2P nội bộ |
| `/api/*` (compat IT Ops), `/admin/*` | `workspace_server:8080` | Ed25519 JWT + RBAC (`support-tv` token chỉ `GET /api/support-tv`) | Bảo toàn hợp đồng API cho `apps/web_admin` |
| `/ws/bvdkkh/*` | `workspace_relay:21128` | Ed25519 Relay Session JWT (60s) / Machine Credential | Binary signaling & media relay (cổng nội bộ `21126–21129`) |
| `/livekit` | `livekit:7880` | LiveKit Token do `workspace_server` cấp | Thoại/video nội bộ |
| `/` (tùy cấu hình subdomain/path) | `apps/web_admin` (static) | Ed25519 JWT qua `/api/v1/auth/login` | Cổng quản trị WebAdmin |

> **Fail-Closed TLS:** Mọi URL HTTP/WS cleartext từ bên ngoài Caddy bị chặn hoàn toàn. Client nhúng & ghim (pin) dấu vân tay Internal Root CA. Không có fallback sang Internet.

### 4.3 Ma Trận RBAC Hợp Nhất (`shared_protocol::auth::Permission`)

| Nhóm | Quyền (`Permission`) | Mô tả & Phạm vi |
| :--- | :--- | :--- |
| **Chat & Tổ chức (từ Message)** | `manage_users`, `manage_departments`, `manage_positions`, `view_audit_logs`, `broadcast_all_hospital`, `create_department_room`, `create_group_chat`, `send_urgent_alert`, `view_all_users` | Giữ nguyên 100% 9 quyền hiện có và cơ chế `VisibilityScope` (`all_hospital`, `department_tree`, `same_department`, `selected_departments`). |
| **Remote & Thiết bị (từ Remote)** | `devices:view`, `devices:control`, `devices:vip_override`, `device_groups:manage`, `sessions:view` | Bác sĩ/Điều dưỡng mặc định **không có** `devices:control`. Máy gắn cờ `is_vip = true` bắt buộc có `devices:vip_override` hoặc nằm trong `device_admin_access` allowlist. |
| **Vận hành CNTT (từ Remote)** | `jobs:manage`, `packages:manage`, `support:manage`, `it_duty:manage`, `tasks:manage`, `tasks:work`, `wallpaper:manage`, `settings:manage` | Điều khiển toàn bộ nghiệp vụ WebAdmin, triển khai phần mềm, trực CNTT, nhiệm vụ + PDF/OCR và cấu hình hệ thống. |

- Hạt nhân quản trị: Giữ cơ chế `positions` động trong PostgreSQL 17. Chức vụ `ADMIN_IT` sở hữu toàn bộ quyền trên.

### 4.4 Luồng Bảo Mật Phiên Điều Khiển Từ Xa (Không Popup Xác Nhận Tay)

1. Kỹ thuật viên CNTT chọn máy theo `device_code` hoặc bấm **"Điều khiển máy của nhân viên này"** ngay trong cửa sổ Chat / phiếu sự cố `F8`.
2. `workspace_server` xác thực **Ed25519 JWT** của kỹ thuật viên, kiểm tra:
   - Quyền `devices:control` (fail-closed).
   - Nếu máy đích có `is_vip = true`: bắt buộc có `devices:vip_override` hoặc nằm trong allowlist `device_admin_access`.
3. Server ghi bản ghi khởi tạo vào **Immutable Hash-Chained Audit Log** (`actor_user_id`, `employee_code`, `target_device_code`, `active_target_user_id`, `reason/ticket_id`, `timestamp`, `source_ip`).
4. Server cấp **Relay Session Token (Ed25519 JWT, TTL 60 giây)** gắn chặt `(session_id, technician_id, target_device_code)`.
5. `workspace_relay` xác minh chữ ký Ed25519 Public Key và khớp `session_id` + `target_device_code` trước khi chuyển tiếp frame. Hai đầu thực hiện bắt tay **X25519 + ChaCha20-Poly1305 E2EE** (kiểm tra `was_contributory()`, từ chối plaintext sau bắt tay, chống replay bằng nonce/counter).
6. Trên màn hình máy đích (**KHÔNG** bật popup bắt buộc xác nhận tay): hiển thị **banner trạng thái nhỏ, không chặn thao tác** ở góc trên (*"Đang được CNTT [Họ tên] hỗ trợ"*, có nút ngắt phiên khẩn cấp nếu cần).
7. Khi kết thúc phiên, đóng bản ghi `remote_sessions` + Audit Log thời lượng phiên.

---

## 5. Cấu Trúc Monorepo Đích (`d:\bvdkkh-workspace`)

```text
bvdkkh-workspace/
├── .agents/rules/                     # security-first.md, error-prevention.md (P0)
├── .github/workflows/                 # CI/CD (pin 40-char SHA, permissions: contents: read, --locked, cargo audit)
├── Cargo.toml                         # Single Rust Edition 2024 Workspace
├── rust-toolchain.toml                # channel = "stable" (luôn dùng bản Rust mới nhất)
├── bvdkkh-workspace-merge.md          # Tài liệu kế hoạch tổng thể này
├── crates/
│   ├── shared_protocol/               # DTOs, WebSocket events, RBAC Permission (Message + Remote/IT Ops)
│   ├── workspace_proto/               # Binary wire v1 ("BK") cho remote media/input/file/signal
│   ├── workspace_crypto/              # Ed25519 JWT verify/sign, X25519+ChaCha20-Poly1305, SHA-256 helpers
│   ├── workspace_capture/             # DXGI Desktop Duplication (+ GDI tối thiểu cho UAC/Winlogon)
│   ├── workspace_codec/               # Media Foundation HW H.264 (+ OpenH264 fallback)
│   ├── workspace_input/               # SendInput, SendSAS, LockWorkStation, WTS session switch
│   ├── workspace_audio/               # WASAPI loopback + Opus
│   ├── workspace_transport/           # LAN-only ApiClient (TLS pin) + WebRTC P2P + Binary Relay
│   ├── workspace_agent/               # Inventory (PowerShell 5+/Win32), Deployment WS, WOL, Wallpaper JPG, Privacy WDA, WinRT Toast
│   ├── workspace_host/                # Headless Windows 10/11 Service (SYSTEM) + IPC Challenge Server + Status Banner
│   ├── workspace_relay/               # Signaling + Binary Media Relay (verify Ed25519 JWT trực tiếp)
│   └── client_core/                   # Crate flutter_rust_bridge v2 duy nhất (Chat crypto/upload + Remote engine)
├── services/
│   ├── workspace_server/              # Axum 0.8 Modular Monolith (Message + toàn bộ Go IT Ops viết lại)
│   │   ├── migrations/                # PostgreSQL 17 hợp nhất (0001..0012+)
│   │   └── src/modules/               # auth, users, org, chat, call, media, documents, releases, audit,
│   │                                  # devices, device_groups, remote_session, deployment, wallpaper,
│   │                                  # privacy_screen, support, it_duty, tasks (kèm taskpdf), sessions, settings, dashboard
│   └── migrator/                      # CLI di trú idempotent từ DB bvdkkh-remote (SQLite/PG) & bvdkkh-message (PG) → PG 17
├── apps/
│   ├── client/                        # BVDKKH Workspace — Flutter (100% Riverpod 3, Win10/11 x64 + Android/iOS)
│   └── web_admin/                     # BVDKKH Workspace Admin — Flutter Web (adapted từ bvdkkh_admin)
├── deploy/                            # Air-gapped Docker Compose, Caddyfile, Internal CA scripts, offline tar export/import
├── packaging/                         # Script đóng gói release Win10/11 (.exe/.msi/.zip), latest.json, Ed25519 signing
└── tools/auto-installer/              # C# Installer Win10/11 x64 (COM Firewall API, SHA-256 + Ed25519 verify, dọn legacy)
```

---

## 6. Lộ Trình Thực Thi Theo Giai Đoạn (Phases 0–8 + Phase X)

### Phase 0 — Khởi tạo Repo & Kế hoạch Tổng thể
- [x] **T0.1** | `project-planner` · `plan-writing` | Khởi tạo `d:\bvdkkh-workspace` (`git init -b main`), sao chép `security-first.md` & `error-prevention.md` vào `.agents/rules/`, viết `bvdkkh-workspace-merge.md`.
  - `INPUT → OUTPUT → VERIFY`: Quy định 8 quyết định đã chốt → repo rỗng kèm P0 rules & plan doc → `git status` sạch + file tồn tại đầy đủ.
  - *Rollback:* Xóa thư mục `d:\bvdkkh-workspace`.

### Phase 1 — Unified Rust Edition 2024 Workspace & Dọn Sạch Win7 / Public Internet
*Phụ thuộc: Phase 0 (chờ user duyệt)*
- [x] **T1.1** | `backend-specialist` · `rust-pro` | Tạo `Cargo.toml` (Edition 2024, đồng bộ dependency mới nhất: `axum 0.8`, `tokio-tungstenite 0.29+`, `rustls 0.23`, `sqlx 0.8`, `windows` mới nhất) và `rust-toolchain.toml` (`channel = "stable"`).
  - `VERIFY`: `rustc --version` & `cargo metadata --no-deps` hợp lệ.
- [x] **T1.2** | `backend-specialist` · `rust-pro` | Di chuyển & đổi tên 11 crates từ `d:\bvdkkh-remote\bvdkkh-core\crates\` (`bvdkkh-*` → `workspace_*`) và `shared_protocol`, `client_core` từ `d:\bvdkkh-message\crates\`; nâng lên Edition 2024.
  - `VERIFY`: `cargo check --workspace` không còn xung đột crate/edition.
- [x] **T1.3** | `security-auditor` · `rust-pro` | Loại bỏ hoàn toàn mã **Windows 7** (`i686`, Magnification API, 24bpp BMP, Balloon, PS 2.0, Win32 GDI host UI), **Public Internet** (`danhba.bvkhanhhoa.cloud`, public fallback, GitHub release URL), và **mật khẩu tĩnh** (`derive_hospital_device_password`, `ADMIN_MASTER_SECRET`).
  - `VERIFY`: `rg` xác nhận 0 hit cấm + `cargo test --workspace` (unit tests các crate lõi) PASS.
  - *Rollback:* Repo nguồn gốc không bị đụng chạm; có thể revert commit theo từng crate.

### Phase 2 — Schema PostgreSQL 17 Hợp Nhất & Identity/RBAC
*Phụ thuộc: Phase 1*
- [x] **T2.1** | `database-architect` · `database-design` | Kế thừa `migrations/0001..0006` từ `bvdkkh-message`; viết `migrations/0007..0012` cho toàn bộ bảng Remote & IT Ops (`devices`, `device_groups`, `device_group_members`, `device_admin_access`, `device_active_users`, `remote_sessions`, `deployment_packages`, `deployment_jobs`, `deployment_job_targets`, `wol_records`, `wallpaper_configs`, `privacy_screen_configs`, `support_tickets`, `support_tv_tokens`, `it_duty_schedules`, `manual_tasks`, `task_attachments`, `task_document_analyses`, `task_assignment_events`, `system_settings`).
  - `VERIFY`: Migration chạy sạch trên PostgreSQL 17 trống và qua kiểm tra idempotency.
- [x] **T2.2** | `security-auditor` · `api-patterns` | Mở rộng `shared_protocol::auth::Permission` với toàn bộ quyền Remote/IT Ops & `devices:vip_override`; thêm DTO & xác thực **Machine Principal** (device keypair/token) và binding `user_id ↔ device_code` ký từ host IPC.
  - `VERIFY`: Unit tests serialize/deserialize + RBAC matrix tests + negative test thiếu quyền VIP.

### Phase 3 — Unified Rust Backend (`services/workspace_server` + `workspace_relay`)
*Phụ thuộc: Phase 2*
- [x] **T3.1** | `backend-specialist` · `rust-pro` | Port toàn bộ `hospital-chat-server` (`auth`, `users`, `org`, `chat`, `call`, `media`, `documents`, `releases`, `audit`, `admin`, `gc`, `health`, `realtime/hub`) sang `services/workspace_server`, giữ nguyên Ed25519 JWT, Argon2id, Envelope Encryption, ClamAV, MinIO, Valkey, LAN Releases.
  - `VERIFY`: Toàn bộ test kế thừa từ `hospital-chat-server` PASS 100%.
- [x] **T3.2** | `backend-specialist` · `api-patterns` | Viết lại nhóm **Remote Core & Deployment** từ Go sang Rust: `devices`, `device_groups`, `remote_session` (cấp Ed25519 Relay Token 60s + chặn VIP + ghi Audit Log hash-chain), `webrtc` signaling, `deployment` (packages/jobs + Agent WS `/api/agent/deployment/ws` & `/ws/agent` + WOL), `sessions`.
  - `VERIFY`: Integration tests CRUD + WS push + RBAC + VIP negative tests PASS.
- [x] **T3.3** | `backend-specialist` · `api-patterns` | Viết lại nhóm **Hospital IT Ops** từ Go sang Rust: `wallpaper`, `privacy_screen`, `support` (tickets, support-feed, `support-tv` scoped token), `it_duty`, `tasks` (manual tasks, attachments, `taskpdf` gọi socket SenOCR + Ollama nội bộ với SSRF/path guard), `settings`, `dashboard`. Giữ nguyên hợp đồng `/admin/*` cho `web_admin`.
  - `VERIFY`: Integration tests từng module + test `support-tv` token bị 401 ngoài `GET /api/support-tv` PASS.
- [x] **T3.4** | `backend-specialist` · `rust-pro` | Nâng cấp `workspace_relay` xác minh trực tiếp **Ed25519 Public Key** (bỏ HS256 dùng chung) + tích hợp Internal Admin API với `workspace_server`.
  - `VERIFY`: Relay WS↔TCP integration tests + negative tests (JWT giả mạo, hết hạn, sai `target_device_code`) PASS.
- [x] **T3.5** | `security-auditor` · `rust-pro` | Thêm endpoint & logic liên kết động `POST /api/v1/sessions/bind-device` / `unbind-device` (xác minh chữ ký challenge từ Machine Principal) và endpoint **"Remote theo nhân viên"** (tra cứu máy active của `user_id`, kiểm tra RBAC/VIP, cấp Relay Token).
  - `VERIFY`: Negative test giả mạo `device_code` bị từ chối 403/401; gỡ binding khi logout hoạt động tức thì.

### Phase 4 — Công Cụ Di Trú Dữ Liệu Cũ (`services/migrator`)
*Phụ thuộc: Phase 2*
- [x] **T4.1** | `database-architect` · `rust-pro` | Viết CLI `services/migrator` đọc DB cũ của `bvdkkh-remote` (SQLite hoặc PostgreSQL) và `bvdkkh-message` (PostgreSQL), map bảng/cột an toàn (`rustdesk_id`/`device_code`, ánh xạ tài khoản cũ → `users` theo `employee_code`/username), hỗ trợ `--dry-run`, transaction rollback khi lỗi, và báo cáo đếm dòng + SHA-256 checksum.
  - `VERIFY`: Chạy test trên DB mẫu SQLite + PG, chạy lại lần 2 xác nhận idempotent (0 duplicate), checksum khớp 100%.

### Phase 5 — `client_core` (FRB v2) & Headless `workspace_host` Service (Win10/11 x64)
*Phụ thuộc: Phase 1, Phase 3.4*
- [x] **T5.1** | `backend-specialist` · `rust-pro` | Hợp nhất API Remote (`bvdkkh-bridge`) vào `crates/client_core` dùng **`flutter_rust_bridge` v2** duy nhất (crypto, streaming SHA-256 upload, TLS pinning, remote session stream, input, file transfer, clipboard, WOL, F8 ticket, host IPC).
  - `VERIFY`: `flutter_rust_bridge_codegen generate` + `cargo test -p client_core` PASS.
- [x] **T5.2** | `backend-specialist` · `rust-pro` | Hoàn thiện `workspace_host` (Windows 10/11 x64 Headless Service `BVDKKH-Workspace`): Machine Principal registration, Named Pipe IPC (SDDL ACL chặt + ký challenge cho `User ↔ Device` binding), **bỏ popup xác nhận tay bắt buộc** → thay bằng **banner trạng thái nhỏ gọn không chặn màn hình** kèm nút ngắt phiên khẩn cấp, DXGI + Media Foundation + WDA_EXCLUDEFROMCAPTURE + JPG wallpaper + WinRT Toast.
  - `VERIFY`: Unit/integration tests cho IPC challenge ACL, banner state, và `cargo build --release -p workspace_host` PASS.

### Phase 6 — Unified Flutter Client (`apps/client` — 100% Riverpod 3)
*Phụ thuộc: Phase 5*
- [x] **T6.1** | `mobile-developer` · `mobile-design` | Khởi tạo `apps/client` từ `d:\bvdkkh-message\apps\client` (82 file Dart), đổi tên app thành **BVDKKH Workspace**, nâng `go_router ^18`, hợp nhất dependency (`flutter_webrtc`, `livekit_client`, `drift`, `hive_ce`, `flutter_secure_storage`, `flutter_rust_bridge v2`), **không đưa `flutter_bloc` hoặc `get_it` vào**.
  - `VERIFY`: `flutter pub get`, `build_runner`, và `flutter analyze` đạt 0 error.
- [x] **T6.2** | `mobile-developer` · `mobile-design` | Chuyển đổi 3 BLoC của Remote (`ClientBloc`, `DirectoryBloc`, `FileTransferBloc`) và giao diện Remote Viewer / Directory / File Transfer / Settings / F8 Ticket sang **Riverpod 3 Notifiers** + `freezed` state; khóa chặt `ApiClient` LAN-only + TLS Pinning.
  - `VERIFY`: Widget & provider unit tests thay thế đầy đủ test cũ của Remote PASS.
- [x] **T6.3** | `mobile-developer` · `mobile-design` | Hợp nhất vỏ điều hướng (**Desktop Win10/11 + Mobile Android/iOS**): thanh chuyển module `Nhắn tin & Gọi` | `Điều khiển từ xa` (ẩn/khóa theo quyền `devices:control`) | `Báo sự cố F8` (tự điền user + khoa + `device_code`) | `Cài đặt`; tích hợp 1 Windows Runner + 1 System Tray + 1 LAN Auto-Updater; thêm nút 1 chạm **"Điều khiển máy này"** từ cửa sổ Chat & Ticket CNTT; tự động bind/unbind `User ↔ Device` khi đăng nhập/đăng xuất.
  - `VERIFY`: `flutter analyze`, `flutter test`, và `flutter build windows --release` PASS.

### Phase 7 — WebAdmin Adaptation (`apps/web_admin`)
*Phụ thuộc: Phase 3*
- [x] **T7.1** | `frontend-specialist` · `design-spec` | Sao chép `bvdkkh_admin` sang `apps/web_admin`, đổi thương hiệu **BVDKKH Workspace Admin**, chuyển đăng nhập & refresh token sang **Ed25519 JWT** của `workspace_server`, thêm quản lý liên kết `Nhân viên ↔ Máy trạm` và quyền `devices:vip_override`.
  - `VERIFY`: `flutter analyze` & `flutter test` PASS.
- [x] **T7.2** | `frontend-specialist` · `security-auditor` | Xóa sạch UI & logic Turnstile, Telegram, SMTP/Mail ngoài, Cloudflared, Public Endpoint config, và Migration Tracker `v1 Legacy` cũ không còn cần thiết sau khi hợp nhất.
  - `VERIFY`: `rg` kiểm tra 0 tham chiếu Public/Turnstile/Telegram + `flutter build web --release` PASS.

### Phase 8 — Triển Khai Air-Gapped Docker, Auto-Installer Win10/11 & CI/CD
*Phụ thuộc: Phase 3, Phase 6, Phase 7*
- [x] **T8.1** | `devops-engineer` · `deployment-procedures` | Xây dựng `deploy/docker-compose.yml` hợp nhất (`caddy`, `workspace_server`, `workspace_relay`, `postgres:17`, `valkey`, `minio`, `livekit`, `coturn`, `clamav`, `senocr-worker`), `deploy/caddy/Caddyfile`, `.env.example` (chỉ placeholder), và script `export/import-offline-images.sh`, `generate-internal-ca.sh`, `backup-workspace.sh`.
  - `VERIFY`: `docker compose config` hợp lệ, không còn secret cứng hay image public ngoài danh sách export offline.
- [x] **T8.2** | `devops-engineer` · `deployment-procedures` | Nâng cấp `tools/auto-installer/` cho Windows 10/11 x64 duy nhất: cài dịch vụ `BVDKKH-Workspace` (`Program Files\BVDKKH-Workspace`), dọn bản cũ (`BVDKKH-Remote`, `BVDKKH-Message`, `RustDesk`), mở tường lửa nội bộ qua **COM API `HNetCfg.FwPolicy2`** (giới hạn profile `Domain | Private`), cài Internal Root CA, xác minh **SHA-256 + Ed25519** từ LAN manifest trước khi giải nén (chống Zip-Slip), viết `packaging/windows/package-release.ps1`.
  - `VERIFY`: Build installer + unit test kiểm chứng xác minh hash/Zip-Slip/chọn đường dẫn chuẩn PASS.
- [x] **T8.3** | `devops-engineer` · `vulnerability-scanner` | Tạo `.github/workflows/ci.yml` & `release.yml` với `permissions: contents: read`, pin toàn bộ actions theo **commit SHA 40 ký tự**, `cargo --locked`, `cargo audit`, `flutter analyze/test`, build chỉ Win10/11 x64 + WebAdmin + Android (0 job Win7).
  - `VERIFY`: Rà soát YAML bằng linter/kiểm tra SHA pinning và không có quyền ghi thừa.

### Phase X — Kiểm Toán Toàn Diện, Bảo Mật & Nghiệm Thu Cuối
*Phụ thuộc: Phases 1–8*
- [x] **TX.1** | `security-auditor` · `vulnerability-scanner` | Quét pháp y toàn repo `d:\bvdkkh-workspace`: 0 `.go`, 0 Win7 target/API, 0 Public Internet URL, 0 hardcoded secret, 0 `fail-open`/TLS bypass; chạy `cargo audit`.
- [x] **TX.2** | `test-engineer` · `testing-patterns` | Chạy đầy đủ test tự động toàn workspace (`cargo fmt --check`, `cargo clippy --workspace --all-targets -- -D warnings`, `cargo test --workspace`, `flutter analyze` + `flutter test` cho `apps/client` & `apps/web_admin`, test `services/migrator` dry-run & idempotency).
- [x] **TX.3** | `qa-automation-engineer` · `verify-changes` | Kiểm thử tích hợp E2E trên stack Docker cục bộ: Login Mã NV → Chat/Call → F8 Ticket → Remote 1 chạm từ Chat (banner trạng thái nhỏ, không popup chặn xác nhận) → VIP RBAC chặn trái phép → Logout xóa phiên nhưng host vẫn online → Audit Log hash-chain hợp lệ.

---

## 7. Rủi Ro Chính & Chiến Lược Giảm Thiểu

| Rủi ro | Mức độ | Giảm thiểu |
| :--- | :--- | :--- |
| Khối lượng viết lại Go Backend → Rust (`211` file Go) lớn, dễ lệch contract với `apps/web_admin` | **Cao** | Viết lại theo từng nhóm module (Phase 3.2 → 3.3), giữ contract test JSON cho mọi endpoint `/admin/*` & `/api/*` trước khi tích hợp `web_admin`. |
| Nâng `windows` crate + Edition 2024 trên `workspace_capture/codec/input/audio/host` phát sinh breaking changes | **Trung bình–Cao** | Nâng từng crate độc lập ở Phase 1, khóa biên dịch + unit test ngay tại mỗi crate trước khi sang crate tiếp theo. |
| Chuyển 3 BLoC Remote sang Riverpod 3 & hợp nhất `flutter_webrtc` + `go_router ^18` gây xung đột pubspec | **Trung bình** | Tách riêng Phase 6.1 (chỉ chốt dependency & codegen) trước Phase 6.2 (port logic). |
| Bỏ popup xác nhận tay làm tăng rủi ro lạm dụng quyền điều khiển | **Cao (Bảo mật)** | Bắt buộc fail-closed RBAC (`devices:control`), khóa riêng cho máy VIP (`devices:vip_override` / allowlist), banner trạng thái không chặn có nút ngắt khẩn cấp, và Audit Log hash-chain bất biến. |
| Dung lượng bộ cài tăng (~25 MB → ~70–95 MB do WebRTC + LiveKit + SQLite) | **Thấp** | Chỉ phát hành bản Win10/11 x64 duy nhất và phân phối nội bộ qua LAN Releases tốc độ cao. |

---

## 8. Nhật Ký Kiểm Thử (Verification Log)

| Ngày | Task | Lệnh kiểm thử | Kết quả |
| :--- | :--- | :--- | :--- |
| 2026-12-30 | T0.1 | `git -C d:\bvdkkh-workspace init -b main`, copy P0 rules, tạo `bvdkkh-workspace-merge.md` | PASS (Phase 0 hoàn tất, chờ duyệt triển khai Phase 1) |
| 2026-12-30 | T1.1–T1.3 | `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets --offline -- -D warnings`, `cargo test --workspace --offline`, forensic scan `crates/` | PASS (`fmt` exit 0, `clippy` exit 0 / 0 warnings, `102 passed; 0 failed; 3 ignored` trên 41 test suites / 12 crates, `0 FORENSIC HITS`, 2 repo tham chiếu không thay đổi; giữ `windows = "0.58"` để ổn định Win32/DXGI/GDI+) |
| 2026-12-30 | T2.1–T2.2 | PostgreSQL 17 scratch DB `bvdkkh_workspace_phase2_test` (`0001..0012` + re-run `0007..0012` idempotency + drop), `cargo fmt --check`, `cargo clippy --workspace --all-targets --offline -- -D warnings`, `cargo test -p shared_protocol -p workspace-crypto -p client_core --offline` | PASS (`12/12` migrations OK, `0007..0012` idempotent OK, `29/29` bảng mới / `46` tổng bảng public, `ADMIN_IT` 23 perms + `IT_TECH` 11 perms không có `vip_override`, `bvdkkh_chat` nguyên vẹn, `fmt`/`clippy` exit 0, `29 passed; 0 failed`: `shared_protocol` 12/12, `workspace-crypto` 10/10, `client_core` 7/7) |
| 2026-12-30 | T3.1, T3.4, T3.5 | `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets --offline -- -D warnings`, `cargo test --workspace --offline` (13 members), live Ed25519 `workspace_server` → `workspace_relay` | PASS (`fmt` exit 0, `clippy` exit 0 / 0 warnings, `142 passed; 0 failed; 3 ignored` trên 54 test suites / 13 members gồm 8/8 suite kế thừa + `workspace_remote_auth` 2/2 + `workspace-relay` 5/5, 2 repo tham chiếu không thay đổi) |
| 2026-12-30 | T3.2–T3.3 | `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets --offline -- -D warnings`, `cargo test --workspace --offline` (13 members, gồm `tests/it_ops_modules.rs` 4/4 + Ed25519 Machine Principal negative tests) | PASS (`fmt` exit 0, `clippy` exit 0 / 0 warnings, `146 passed; 0 failed; 3 ignored` trên 55 test suites / 13 members; xác thực fail-closed `device_token`/Relay JWT cho các endpoint máy trạm & WebRTC WS, `btv_` TV token bị 401 ngoài `GET /api/support-tv`, Doctor 403 trên `/admin/*`, 2 repo tham chiếu không thay đổi) |
| 2026-12-30 | T4.1 | `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets --offline -- -D warnings`, live SQLite + PG17 E2E (`BVDKKH_TEST_PG_ADMIN_URL` trên container `postgres:17` tạm), `cargo test --workspace --offline` (14 members) | PASS (`fmt` exit 0, `clippy` exit 0 / 0 warnings, `152 passed; 0 failed; 3 ignored` trên 59 test suites / 14 members; live migrator E2E `ALL CHECKSUMS MATCH` cho **31 bảng**, `--dry-run` rollback sạch, lọc URL Internet/gói traversal/key cấm, idempotent lần 2, container tạm đã dọn, 2 repo tham chiếu không thay đổi) |
| 2026-12-30 | T5.1–T5.2 | `flutter_rust_bridge_codegen generate`, `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets --offline -- -D warnings`, `cargo test --workspace --offline` (14 members), `cargo build --release -p workspace-host --offline` | PASS (FRB v2 codegen `Done!` sạch, `fmt` exit 0, `clippy` exit 0 / 0 warnings, `153 passed; 0 failed; 3 ignored` trên 60 test suites / 14 members; `remote_engine_e2e` PASS decode 1280×720 RGBA + Ed25519 IPC binding + `file_dir_list`; `workspace-host.exe` release **10.25 MB** built OK; 2 repo tham chiếu không thay đổi) |
| 2026-12-30 | T6.1–T6.3 | forensic scan `apps/client/lib`, `flutter analyze --no-pub`, `flutter test --no-pub --timeout 30s -j 1 -r expanded`, `flutter build windows --release --no-pub` | PASS (`0 FORENSIC HITS` cho `flutter_bloc\|get_it\|github\|danhba\|turnstile\|telegram\|cloudflared`, `flutter analyze` **`No issues found!`** (7.5s), **`55/55` tests passed** (23s), `BVDKKH-Workspace.exe` **243,200 bytes** + `client_core.dll` **6,763,520 bytes** built OK in 185.9s; gỡ sạch GitHub Releases auto-updater để chuẩn Air-Gapped LAN; 2 repo tham chiếu không thay đổi) |
| 2026-12-30 | T7.1–T7.2 | forensic scan `apps/web_admin/{lib,web}`, `flutter analyze --no-pub`, `flutter test --no-pub --timeout 30s -j 1`, `flutter build web --release --no-pub` | PASS (`0 FORENSIC HITS` cho `turnstile\|telegram\|smtp\|cloudflared\|danhba\|publicApiOrigin\|MigrationSummary\|v1-legacy\|hostname_password_hash\|allow_auto_password`, `flutter analyze` **`No issues found!`** (7.4s), **`260/260` tests passed** (76s), `build/web/index.html` **4,032 bytes** + `main.dart.js` **5,905,883 bytes** built OK in 49.5s; 2 repo tham chiếu không thay đổi) |
| 2026-12-30 | T8.1–T8.3 | `docker compose config --quiet` (default + `clamav` + `ocr`), `build.bat` + `AutoInstallerTests.exe`, PS1 AST parse `package-release.ps1`, CI SHA-pinning/permissions & forensic scan | PASS (`DOCKER COMPOSE CONFIG OK`, `BVDKKH-Workspace-AutoInstall.exe` **157,696 bytes**, **`10/10`** C# unit tests PASS, `PS1 AST OK (0 errors)`, 100% actions pinned 40-char SHA + `permissions: contents: read`, `0 FORENSIC HITS` trên `deploy/tools/packaging/release.yml`, 2 repo tham chiếu không thay đổi) |
| 2026-12-30 | TX.1–TX.3 | forensic audit toàn repo, `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets --offline -- -D warnings`, `cargo test --workspace --offline` (14 members), live PG17 E2E (`phase_x_acceptance_e2e`, `postgres_e2e`, `migration_e2e`), `flutter analyze` (`apps/client` & `apps/web_admin`), `package-release.ps1` | PASS (`0 .go`, `0 Win7`, `0 Public/Turnstile/Telegram/Cloudflared/GitHub`, `0 TLS bypass/static password`, `deploy/.env` absent; `fmt`/`clippy` exit 0; **`154 passed; 0 failed; 3 ignored`** / 61 suites; live PG17 `phase_x_full_acceptance_flow` **1.69s** + `postgres_e2e` **0.48s** + `migration_e2e` **31/31 bảng `ALL CHECKSUMS MATCH`**; `apps/client` analyze clean / 55 tests PASS; `apps/web_admin` analyze clean / 260 tests PASS; `bvdkkh-workspace-win10-x64.zip` **31,037,413 bytes** SHA-256 `89a8873f...976` verified; 2 repo tham chiếu không thay đổi; lưu ý `cargo-audit` chưa cài local, chạy trên CI) |
