// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

enum NotificationPermissionState {
  prompt,
  granted,
  denied,
  insecure,
  unsupported,
  embedded,
  dismissed,
  failed,
}

class NotificationPermission {
  NotificationPermission({
    required this.secureContext,
    required this.supported,
    required this.topLevel,
    required this.readPermission,
    required this.requestPermission,
  }) {
    refresh();
  }

  final bool secureContext;
  final bool supported;
  final bool topLevel;
  final String Function() readPermission;
  final Future<String> Function() requestPermission;
  NotificationPermissionState state = NotificationPermissionState.prompt;
  bool _requesting = false;

  void refresh() {
    if (!secureContext) {
      state = NotificationPermissionState.insecure;
    } else if (!supported) {
      state = NotificationPermissionState.unsupported;
    } else {
      try {
        final current = readPermission();
        state = switch (current) {
          'granted' => NotificationPermissionState.granted,
          'denied' => NotificationPermissionState.denied,
          'default' when !topLevel => NotificationPermissionState.embedded,
          'default' when state == NotificationPermissionState.dismissed =>
            state,
          'default' => NotificationPermissionState.prompt,
          _ => NotificationPermissionState.failed,
        };
      } catch (_) {
        state = NotificationPermissionState.failed;
      }
    }
  }

  Future<void> request() async {
    if (_requesting) return;
    refresh();
    if (state != NotificationPermissionState.prompt &&
        state != NotificationPermissionState.dismissed) {
      return;
    }
    _requesting = true;
    try {
      // Invoke synchronously from the click handler, before any await.
      final result = await requestPermission();
      state = switch (result) {
        'granted' => NotificationPermissionState.granted,
        'denied' => NotificationPermissionState.denied,
        'default' => NotificationPermissionState.dismissed,
        _ => NotificationPermissionState.failed,
      };
    } catch (_) {
      state = NotificationPermissionState.failed;
    } finally {
      _requesting = false;
    }
  }

  String get guidance => switch (state) {
        NotificationPermissionState.insecure =>
          'Trang hiện không có kết nối bảo mật. Hãy truy cập web admin qua HTTPS với chứng chỉ hợp lệ, rồi bấm Bật thông báo. HTTP qua IP mạng nội bộ không xin được quyền thông báo hệ thống.',
        NotificationPermissionState.denied =>
          'Thông báo đã bị trình duyệt chặn. Bấm biểu tượng thông tin trang bên trái địa chỉ → Quyền trang web / Cài đặt trang web → Thông báo → Cho phép. Sau đó quay lại trang này và bấm Kiểm tra lại.',
        NotificationPermissionState.embedded =>
          'Hãy mở web admin trong một tab trình duyệt riêng, rồi bấm Bật thông báo để cấp quyền.',
        NotificationPermissionState.unsupported =>
          'Trình duyệt này không hỗ trợ thông báo hệ thống cho trang web. Hãy mở web admin bằng Chrome, Edge hoặc Firefox bản cập nhật.',
        NotificationPermissionState.dismissed =>
          'Bạn chưa chọn Cho phép. Bấm Bật thông báo và chọn Cho phép trong hộp hỏi của trình duyệt. Nếu hộp hỏi bị thu gọn, bấm biểu tượng thông báo bên cạnh thanh địa chỉ.',
        NotificationPermissionState.failed =>
          'Chưa mở được hộp xin quyền. Kiểm tra mục Thông báo trong quyền trang web, sau đó thử lại. Nếu máy có chính sách quản lý trình duyệt, hãy liên hệ quản trị viên.',
        _ => '',
      };

  String get summary => switch (state) {
        NotificationPermissionState.insecure =>
          'Cần HTTPS để xin quyền thông báo hệ thống.',
        NotificationPermissionState.denied =>
          'Trình duyệt đang chặn thông báo. Bấm Hướng dẫn để cấp lại quyền.',
        NotificationPermissionState.embedded =>
          'Hãy mở web admin trong tab riêng để cấp quyền.',
        NotificationPermissionState.unsupported =>
          'Thông báo hệ thống chưa được hỗ trợ ở đây.',
        NotificationPermissionState.dismissed =>
          'Chưa chọn Cho phép. Hãy thử lại hoặc kiểm tra biểu tượng thông báo trên thanh địa chỉ.',
        NotificationPermissionState.failed =>
          'Không mở được hộp xin quyền. Bấm Hướng dẫn để kiểm tra.',
        NotificationPermissionState.granted =>
          'Đã cấp quyền thông báo hệ thống.',
        NotificationPermissionState.prompt =>
          'Hãy chọn Cho phép trong hộp hỏi của trình duyệt.',
      };

  bool get needsGuidance => switch (state) {
        NotificationPermissionState.insecure ||
        NotificationPermissionState.denied ||
        NotificationPermissionState.embedded ||
        NotificationPermissionState.unsupported ||
        NotificationPermissionState.failed =>
          true,
        _ => false,
      };
}
