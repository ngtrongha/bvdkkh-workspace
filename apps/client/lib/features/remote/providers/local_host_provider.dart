import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../chat/providers/chat_providers.dart';

/// Formats a 9-digit remote device code as `XXX XXX XXX` for quick reading.
String formatDeviceCode(String raw) {
  final clean = raw.replaceAll(RegExp(r'\s+'), '');
  if (clean.length == 9 && RegExp(r'^\d{9}$').hasMatch(clean)) {
    return '${clean.substring(0, 3)} ${clean.substring(3, 6)} ${clean.substring(6, 9)}';
  }
  return raw.trim();
}

final class LocalHostStatus {
  const LocalHostStatus({
    this.connected = false,
    this.deviceCode = '',
    this.hostname = '',
    this.serviceRunning = false,
    this.hostReady = false,
    this.tempPassword = '',
    this.vipLocked = false,
    this.hasCustomPassword = false,
    this.passwordMode = '',
    this.accessMode = '',
    this.version = '',
    this.error,
  });

  final bool connected;
  final String deviceCode;
  final String hostname;
  final bool serviceRunning;
  final bool hostReady;
  final String tempPassword;
  final bool vipLocked;
  final bool hasCustomPassword;
  final String passwordMode;
  final String accessMode;
  final String version;
  final String? error;

  factory LocalHostStatus.fromIpcJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      return const LocalHostStatus(error: 'Phản hồi IPC không hợp lệ.');
    }
    if (decoded['ok'] != true) {
      return LocalHostStatus(
        connected: false,
        error: decoded['message'] as String? ?? 'Chưa kết nối dịch vụ nền.',
      );
    }
    final statusObj = decoded['status'];
    final status = statusObj is Map<String, dynamic>
        ? statusObj
        : const <String, dynamic>{};
    final dataObj = decoded['data'];
    final data = dataObj is Map<String, dynamic>
        ? dataObj
        : const <String, dynamic>{};

    final deviceCode =
        (status['device_code'] as String?) ??
        (decoded['device_code'] as String?) ??
        '';
    final tempPassword =
        (status['temp_password'] as String?) ??
        (data['temp_password'] as String?) ??
        '';

    return LocalHostStatus(
      connected: true,
      deviceCode: deviceCode.trim(),
      hostname: (status['hostname'] as String? ?? '').trim(),
      serviceRunning: status['service_running'] as bool? ?? false,
      hostReady:
          (status['host_ready'] as bool?) ??
          (decoded['host_ready'] as bool?) ??
          false,
      tempPassword: tempPassword,
      vipLocked: status['vip_locked'] as bool? ?? false,
      hasCustomPassword: status['has_custom_password'] as bool? ?? false,
      passwordMode: status['password_mode'] as String? ?? '',
      accessMode: status['access_mode'] as String? ?? '',
      version: status['version'] as String? ?? '',
    );
  }

  bool get isServiceActive =>
      serviceRunning || (connected && deviceCode.isNotEmpty);
}

class LocalHostController extends Notifier<LocalHostStatus> {
  @override
  LocalHostStatus build() => _queryStatus();

  LocalHostStatus _queryStatus() {
    try {
      final raw = ref
          .read(rustCoreServiceProvider)
          .hostIpcCommand(reqJson: '{"cmd":"status","payload":{}}');
      return LocalHostStatus.fromIpcJson(raw);
    } catch (err) {
      return LocalHostStatus(connected: false, error: err.toString());
    }
  }

  void refresh() {
    state = _queryStatus();
  }

  void refreshTempPassword() {
    try {
      final raw = ref
          .read(rustCoreServiceProvider)
          .hostIpcCommand(
            reqJson: '{"cmd":"refresh_temp_password","payload":{}}',
          );
      final next = LocalHostStatus.fromIpcJson(raw);
      if (next.connected) {
        state = next;
      } else {
        state = _queryStatus();
      }
    } catch (err) {
      state = LocalHostStatus(
        connected: state.connected,
        deviceCode: state.deviceCode,
        hostname: state.hostname,
        serviceRunning: state.serviceRunning,
        hostReady: state.hostReady,
        tempPassword: state.tempPassword,
        vipLocked: state.vipLocked,
        hasCustomPassword: state.hasCustomPassword,
        passwordMode: state.passwordMode,
        accessMode: state.accessMode,
        version: state.version,
        error: err.toString(),
      );
    }
  }
}

final localHostProvider =
    NotifierProvider<LocalHostController, LocalHostStatus>(
      LocalHostController.new,
    );
