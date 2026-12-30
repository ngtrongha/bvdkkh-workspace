---
name: security-first
version: 1.0.0
priority: P0
trigger: always_on
---

# Security First — Bảo Mật Luôn Là Ưu Tiên Hàng Đầu (P0)

> **QUY TẮC TỐI THƯỢNG (P0 — ALWAYS ON):** Trong mọi tác vụ thiết kế, lập trình, cấu hình, triển khai, tài liệu hóa hay sửa lỗi, **BẢO MẬT LUÔN ĐƯỢC ĐẶT LÊN HÀNG ĐẦU**, cao hơn tốc độ, sự tiện lợi hoặc các giải pháp tạm thời.

---

## 1. Nguyên Tắc Bất Di Bất Dịch (Fail-Closed & Deny-by-Default)

- Khi tồn tại bất kỳ sự mơ hồ, thiếu cấu hình, hoặc xung đột giữa tiện ích và an toàn: **BẮT BUỘC chọn phương án `fail-closed` (từ chối mặc định)**.
- Không bao giờ chấp nhận cơ chế `fail-open`, fallback về trạng thái không xác thực (`auto_auth` không kiểm tra), hoặc bỏ qua kiểm tra bảo mật chỉ để "chạy cho được".
- Nếu giải pháp an toàn đòi hỏi cấu hình bổ sung từ phía vận hành (như xoay vòng khóa/mật khẩu, cài đặt Root CA), phải thiết kế sẵn công cụ/hướng dẫn chuẩn và cảnh báo rõ cho người dùng thay vì hạ chuẩn bảo mật trong mã nguồn.

## 2. Không Bí Mật Cứng & Bảo Vệ Dữ Liệu Nội Bộ (Zero Hardcoded Secrets)

- **CẤM TUYỆT ĐỐI** commit hoặc nhúng mật khẩu, token, API secret, private key, hoặc salt tĩnh (`HOSPITAL_SECRET_SALT`, `ADMIN_MASTER_SECRET`, `SIGN_KEY`, mật khẩu SMB/DB) vào mã nguồn, file cấu hình mẫu, `Dockerfile`, tài liệu `.md`/`.docx`, hay hình ảnh.
- Bí mật runtime chỉ được nạp qua biến môi trường hoặc lưu trữ an toàn trên máy bằng Win32 DPAPI + SDDL ACL (chỉ `SYSTEM`/`Administrators` và user sở hữu đọc được).
- Không gửi IP nội bộ, kiến trúc mạng bệnh viện hoặc dữ liệu cấu hình ra dịch vụ bên thứ ba trên Internet (ví dụ: render sơ đồ cục bộ thay vì gửi ra `kroki.io`).

## 3. Xác Thực, Phân Quyền & Mật Mã

- Kiểm tra quyền chặt chẽ (`admin`, `super_admin`, `VIP Lock`, `View-Only`, `IPC`, `Relay` ownership) ở cả server lẫn host/client; không bao giờ tin dữ liệu phân quyền do client tự khai báo.
- Cấm dùng PIN hoặc mật khẩu mặc định (như `'1234'`, `'1qazZAQ!'`); mọi PIN/secret phải được băm bằng KDF có salt (PBKDF2-HMAC-SHA256 hoặc tương đương), so sánh **constant-time**, và có rate-limit/lockout khi nhập sai nhiều lần.
- Kênh E2EE phải kiểm tra tính hợp lệ của khóa (`was_contributory()`), từ chối frame plaintext sau khi bắt tay mã hóa, và tách riêng token theo vai trò (`host` vs `viewer`) kèm chống replay.

## 4. TLS Bắt Buộc & Chống Injection / SSRF

- Luôn sử dụng **HTTPS / WSS** (qua Internal Root CA đối với mạng LAN `172.16.3.28`); **CẤM TUYỆT ĐỐI** tắt xác minh TLS (`ServerCertificateValidationCallback = { $true }`, `InsecureSkipVerify: true`, `allow_insecure_tls`) hoặc tự động hạ cấp xuống HTTP/WS cleartext.
- Mọi URL tải về từ cấu hình/server (`image_url`, `download_url`, cập nhật) phải qua kiểm tra **same-origin** hoặc allowlist tên miền tin cậy.
- Chống triệt để Command Injection (không nội suy `%*`/input vào shell hay `cmd.exe /C`), SQL Injection, XML/CDATA Injection (escape dữ liệu đưa vào Toast/XML), và Path Traversal / Zip Slip.

## 5. Bộ Cài Đặt, Endpoint Windows & Chuỗi Cung Ứng CI/CD

- Mọi tệp cài đặt/cập nhật/chứng chỉ phát hành phải được xác minh **SHA-256 (constant-time)** từ manifest trước khi giải nén hoặc thực thi; giải nén bắt buộc kiểm tra Zip Slip và giới hạn kích thước/số tệp.
- Thư mục dữ liệu/staging/rollback phải được siết ACL (`SYSTEM` + `Administrators`); nạp DLL/công cụ hệ thống bằng đường dẫn tuyệt đối (`System32`, `LOAD_LIBRARY_SEARCH_SYSTEM32`, thư mục chứa executable); quy tắc Firewall giới hạn profile `Domain | Private` và dải mạng nội bộ.
- Mọi GitHub Actions workflow phải đặt `permissions: contents: read` ở top-level, pin toàn bộ actions theo **commit SHA 40 ký tự**, dùng `--locked` cho Cargo, và chạy kiểm tra lỗ hổng phụ thuộc (`cargo audit`, `govulncheck`).

## 6. Cổng Kiểm Tra Bảo Mật Bắt Buộc Trước Khi Hoàn Thành

- Trước khi kết thúc bất kỳ thay đổi mã nguồn nào, Agent phải tự rà soát diff theo các mục 1–5 và chạy đầy đủ unit/integration test (bao gồm **negative security tests** kiểm chứng hành vi từ chối khi tấn công hoặc cấu hình sai).
