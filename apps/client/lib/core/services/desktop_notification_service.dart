import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../features/settings/providers/settings_providers.dart';
import 'client_log_service.dart';
import 'desktop_system_service.dart';
import 'sound_alert_service.dart';

/// Native desktop notification wrapper using `flutter_local_notifications`
/// (Windows Toast via C++/WinRT) with fallback to native Win32 tray balloons.
class DesktopNotificationService {
  DesktopNotificationService({
    FlutterLocalNotificationsPlugin? plugin,
    DesktopSystemService? desktopSystem,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
       _desktopSystem = desktopSystem;

  final FlutterLocalNotificationsPlugin _plugin;
  final DesktopSystemService? _desktopSystem;
  bool _initialized = false;
  int _nextId = 1;

  void Function(String? payload)? onNotificationTapped;

  Future<void> initialize() async {
    if (_initialized) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) {
      _initialized = true;
      return;
    }
    try {
      const windowsSettings = WindowsInitializationSettings(
        appName: 'BVDKKH Workspace',
        appUserModelId: 'vn.bvdkkh.message',
        guid: 'a8e51789-4c23-4b92-9f41-7e83d5b2019c',
        groupName: 'bvdkkh_message',
      );
      const settings = InitializationSettings(windows: windowsSettings);
      await _plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: (response) {
          onNotificationTapped?.call(response.payload);
        },
      );
      _initialized = true;
    } catch (err) {
      ClientLogService.instance.warn(
        'notify',
        'Failed initializing Windows Toast notifications',
        error: err,
      );
    }
  }

  Future<void> _fallbackBalloon({
    required String title,
    required String message,
  }) async {
    try {
      await _desktopSystem?.showTrayBalloon(
        title: title,
        message: message,
        playSound: false,
      );
    } catch (_) {}
  }

  Future<void> showMessageNotification({
    required AppSettings settings,
    required String senderName,
    required String roomTitle,
    required String preview,
    required bool isUrgent,
    String? conversationId,
  }) async {
    if (!settings.desktopNotificationsEnabled) return;
    if (SoundAlertService.isWithinQuietHours(settings) &&
        !(isUrgent && settings.urgentBypassMute)) {
      return;
    }
    final body = settings.hideMessagePreview
        ? (isUrgent
              ? 'Cảnh báo hội chẩn khẩn cấp mới'
              : 'Tin nhắn nội bộ mới')
        : preview;
    final title = isUrgent ? '[KHẨN] $roomTitle' : '$senderName • $roomTitle';

    await initialize();
    if (!_initialized) {
      await _fallbackBalloon(title: title, message: body);
      return;
    }

    try {
      await _plugin.show(
        id: _nextId++,
        title: title,
        body: body,
        payload: conversationId == null ? null : 'conv:$conversationId',
        notificationDetails: NotificationDetails(
          windows: WindowsNotificationDetails(
            scenario: isUrgent ? WindowsNotificationScenario.urgent : null,
            duration: isUrgent
                ? WindowsNotificationDuration.long
                : WindowsNotificationDuration.short,
          ),
        ),
      );
    } catch (err) {
      ClientLogService.instance.warn(
        'notify',
        'showMessageNotification failed, falling back to tray balloon',
        error: err,
      );
      await _fallbackBalloon(title: title, message: body);
    }
  }

  Future<void> showIncomingCallNotification({
    required AppSettings settings,
    required String callerName,
    required bool isVideo,
    required String callId,
  }) async {
    if (!settings.desktopNotificationsEnabled) return;
    final title = isVideo
        ? 'Cuộc gọi video nội bộ đến'
        : 'Cuộc gọi thoại nội bộ đến';

    await initialize();
    if (!_initialized) {
      await _fallbackBalloon(title: title, message: callerName);
      return;
    }

    try {
      await _plugin.show(
        id: _nextId++,
        title: title,
        body: callerName,
        payload: 'call:$callId',
        notificationDetails: const NotificationDetails(
          windows: WindowsNotificationDetails(
            scenario: WindowsNotificationScenario.incomingCall,
            duration: WindowsNotificationDuration.long,
          ),
        ),
      );
    } catch (err) {
      ClientLogService.instance.warn(
        'notify',
        'showIncomingCallNotification failed, falling back to tray balloon',
        error: err,
      );
      await _fallbackBalloon(title: title, message: callerName);
    }
  }

  Future<void> showUpdateReadyNotification({
    required AppSettings settings,
    required String version,
  }) async {
    if (!settings.desktopNotificationsEnabled) return;
    await initialize();
    if (!_initialized) return;
    try {
      await _plugin.show(
        id: _nextId++,
        title: 'Đã sẵn sàng cập nhật BVDKKH Workspace',
        body:
            'Phiên bản v$version đã tải xong và xác minh SHA-256. Nhấn để cài đặt & khởi động lại.',
        payload: 'update:$version',
        notificationDetails: const NotificationDetails(
          windows: WindowsNotificationDetails(
            duration: WindowsNotificationDuration.long,
          ),
        ),
      );
    } catch (_) {}
  }

  Future<void> showTestNotification(AppSettings settings) async {
    await initialize();
    if (!_initialized) return;
    try {
      await _plugin.show(
        id: _nextId++,
        title: 'BVDKKH Workspace',
        body: 'Thông báo desktop Windows đang hoạt động bình thường',
        notificationDetails: const NotificationDetails(
          windows: WindowsNotificationDetails(
            duration: WindowsNotificationDuration.short,
          ),
        ),
      );
    } catch (_) {}
  }
}

final desktopNotificationServiceProvider = Provider<DesktopNotificationService>(
  (ref) => DesktopNotificationService(
    desktopSystem: ref.watch(desktopSystemServiceProvider),
  ),
);
