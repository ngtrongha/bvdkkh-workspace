import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../chat/providers/chat_providers.dart';

/// Privileged host keys that must never be mutated through `update_settings` IPC.
const Set<String> _kPrivilegedHostKeys = {
  'api_internal',
  'api_origin',
  'relay_host',
  'tcp_signal_port',
  'tcp_relay_port',
  'ws_relay_port',
  'allow_insecure_tls',
  'ui_locked',
  'tech_pin_sha256',
};

/// Formats a 9-digit remote device code as `XXX XXX XXX` for quick reading.
String formatDeviceCode(String raw) {
  final clean = raw.replaceAll(RegExp(r'\s+'), '');
  if (clean.length == 9 && RegExp(r'^\d{9}$').hasMatch(clean)) {
    return '${clean.substring(0, 3)} ${clean.substring(3, 6)} ${clean.substring(6, 9)}';
  }
  return raw.trim();
}

final class IncomingHostSession {
  const IncomingHostSession({
    required this.sessionId,
    this.callerName = '',
    this.peerIp = '',
    this.state = 'pending',
    this.allowInput = true,
    this.allowClipboard = true,
    this.allowFileTransfer = true,
    this.allowAudio = true,
    this.callerHostname = '',
    this.callerDeviceCode = '',
    this.sessionMode = '',
    this.isPriority = false,
  });

  final String sessionId;
  final String callerName;
  final String peerIp;
  final String state;
  final bool allowInput;
  final bool allowClipboard;
  final bool allowFileTransfer;
  final bool allowAudio;
  final String callerHostname;
  final String callerDeviceCode;
  final String sessionMode;
  final bool isPriority;

  bool get isActive => state == 'active';

  factory IncomingHostSession.fromJson(Map<String, dynamic> json) =>
      IncomingHostSession(
        sessionId: json['session_id'] as String? ?? '',
        callerName: json['caller_name'] as String? ?? '',
        peerIp: json['peer_ip'] as String? ?? '',
        state: json['state'] as String? ?? 'pending',
        allowInput: json['allow_input'] as bool? ?? true,
        allowClipboard: json['allow_clipboard'] as bool? ?? true,
        allowFileTransfer: json['allow_file_transfer'] as bool? ?? true,
        allowAudio: json['allow_audio'] as bool? ?? true,
        callerHostname: json['caller_hostname'] as String? ?? '',
        callerDeviceCode: json['caller_device_code'] as String? ?? '',
        sessionMode: json['session_mode'] as String? ?? '',
        isPriority: json['is_priority'] as bool? ?? false,
      );
}

final class LocalHostStatus {
  const LocalHostStatus({
    this.connected = false,
    this.deviceCode = '',
    this.hostname = '',
    this.serviceInstalled = false,
    this.serviceRunning = false,
    this.hostReady = false,
    this.isPortable = false,
    this.apiRoute = 'internal',
    this.tempPassword = '',
    this.hasCustomPassword = false,
    this.passwordMode = 'both',
    this.accessMode = 'both',
    this.privacyCurtainActive = false,
    this.vipLocked = false,
    this.hasUnlockPin = false,
    this.version = '',
    this.incomingSessions = const [],
    this.settings = const {},
    this.lastMessage,
    this.error,
  });

  final bool connected;
  final String deviceCode;
  final String hostname;
  final bool serviceInstalled;
  final bool serviceRunning;
  final bool hostReady;
  final bool isPortable;
  final String apiRoute;
  final String tempPassword;
  final bool hasCustomPassword;
  final String passwordMode;
  final String accessMode;
  final bool privacyCurtainActive;
  final bool vipLocked;
  final bool hasUnlockPin;
  final String version;
  final List<IncomingHostSession> incomingSessions;
  final Map<String, dynamic> settings;
  final String? lastMessage;
  final String? error;

  bool get isServiceActive =>
      serviceRunning || (connected && deviceCode.isNotEmpty);

  bool get uiLocked => settings['ui_locked'] as bool? ?? true;

  bool get hasTechPin =>
      (settings['tech_pin_sha256'] as String? ?? '').isNotEmpty;

  String get permissionProfile =>
      settings['permission_profile'] as String? ?? 'custom';

  bool boolSetting(String key, {bool fallback = false}) =>
      settings[key] as bool? ?? fallback;

  int intSetting(String key, {int fallback = 0}) {
    final v = settings[key];
    if (v is int) return v;
    if (v is num) return v.toInt();
    return fallback;
  }

  String stringSetting(String key, {String fallback = ''}) =>
      settings[key] as String? ?? fallback;

  List<String> stringListSetting(String key) {
    final raw = settings[key];
    if (raw is List) {
      return raw.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList();
    }
    return const [];
  }

  factory LocalHostStatus.fromIpcJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      return const LocalHostStatus(error: 'Phản hồi IPC không hợp lệ.');
    }
    final message = decoded['message'] as String?;
    if (decoded['ok'] != true) {
      return LocalHostStatus(
        connected: false,
        error: message ?? 'Chưa kết nối dịch vụ nền.',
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

    final rawSettings = status['settings'];
    final settings = rawSettings is Map<String, dynamic>
        ? Map<String, dynamic>.from(rawSettings)
        : const <String, dynamic>{};

    final rawIncoming = status['incoming_sessions'];
    final incomingSessions = rawIncoming is List
        ? rawIncoming
              .whereType<Map<String, dynamic>>()
              .map(IncomingHostSession.fromJson)
              .toList()
        : const <IncomingHostSession>[];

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
      serviceInstalled: status['service_installed'] as bool? ?? false,
      serviceRunning: status['service_running'] as bool? ?? false,
      hostReady:
          (status['host_ready'] as bool?) ??
          (decoded['host_ready'] as bool?) ??
          false,
      isPortable: status['is_portable'] as bool? ?? false,
      apiRoute: status['api_route'] as String? ?? 'internal',
      tempPassword: tempPassword,
      hasCustomPassword: status['has_custom_password'] as bool? ?? false,
      passwordMode: status['password_mode'] as String? ?? 'both',
      accessMode: status['access_mode'] as String? ?? 'both',
      privacyCurtainActive:
          (status['privacy_curtain_active'] as bool?) ??
          (decoded['privacy_curtain_active'] as bool?) ??
          false,
      vipLocked: status['vip_locked'] as bool? ?? false,
      hasUnlockPin: status['has_unlock_pin'] as bool? ?? false,
      version: status['version'] as String? ?? '',
      incomingSessions: incomingSessions,
      settings: settings,
      lastMessage: message,
    );
  }

  LocalHostStatus withError(String err) => LocalHostStatus(
    connected: connected,
    deviceCode: deviceCode,
    hostname: hostname,
    serviceInstalled: serviceInstalled,
    serviceRunning: serviceRunning,
    hostReady: hostReady,
    isPortable: isPortable,
    apiRoute: apiRoute,
    tempPassword: tempPassword,
    hasCustomPassword: hasCustomPassword,
    passwordMode: passwordMode,
    accessMode: accessMode,
    privacyCurtainActive: privacyCurtainActive,
    vipLocked: vipLocked,
    hasUnlockPin: hasUnlockPin,
    version: version,
    incomingSessions: incomingSessions,
    settings: settings,
    error: err,
  );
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

  bool _exec(String cmd, Map<String, dynamic> payload) {
    try {
      final reqJson = jsonEncode({'cmd': cmd, 'payload': payload});
      final raw = ref.read(rustCoreServiceProvider).hostIpcCommand(reqJson: reqJson);
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic> && decoded['ok'] == true) {
        final next = LocalHostStatus.fromIpcJson(raw);
        if (next.connected) {
          state = next;
        } else {
          state = _queryStatus();
        }
        return true;
      }
      final errMsg = decoded is Map<String, dynamic>
          ? (decoded['message'] as String? ?? 'Thao tác thất bại ($cmd).')
          : 'Phản hồi IPC không hợp lệ.';
      state = state.withError(errMsg);
      return false;
    } catch (err) {
      state = state.withError(err.toString());
      return false;
    }
  }

  void refresh() {
    state = _queryStatus();
  }

  bool refreshTempPassword() => _exec('refresh_temp_password', const {});

  bool setFixedPassword(String password) =>
      _exec('set_password', {'password': password});

  bool setPasswordMode(String mode, {int? tempLen, bool? numericOnly}) {
    final payload = <String, dynamic>{'mode': mode};
    if (tempLen != null) payload['temp_len'] = tempLen;
    if (numericOnly != null) payload['numeric_only'] = numericOnly;
    return _exec('set_password_mode', payload);
  }

  bool setAccessMode(String mode) => _exec('set_access_mode', {'mode': mode});

  bool updateHostSettings(Map<String, dynamic> patch) {
    final sanitized = <String, dynamic>{};
    for (final entry in patch.entries) {
      if (!_kPrivilegedHostKeys.contains(entry.key)) {
        sanitized[entry.key] = entry.value;
      }
    }
    if (sanitized.isEmpty) return false;
    return _exec('update_settings', sanitized);
  }

  bool setPrivacyCurtain(bool enabled) =>
      _exec('set_privacy_curtain', {'enabled': enabled});

  bool setUnlockPin(String pin) => _exec('set_unlock_pin', {'pin': pin});

  bool setUiLocked(bool locked, {String? pin}) {
    final payload = <String, dynamic>{'locked': locked};
    if (pin != null && pin.isNotEmpty) payload['pin'] = pin;
    return _exec('set_ui_locked', payload);
  }

  bool setTechPin({String currentPin = '', required String newPin}) =>
      _exec('set_tech_pin', {'current_pin': currentPin, 'pin': newPin});

  bool syncWallpaper() => _exec('sync_wallpaper', const {});

  bool acceptIncoming(String sessionId) =>
      _exec('accept_incoming', {'session_id': sessionId});

  bool rejectIncoming(String sessionId) =>
      _exec('reject_incoming', {'session_id': sessionId});

  bool disconnectIncoming(String sessionId) =>
      _exec('disconnect_incoming', {'session_id': sessionId});

  bool setIncomingPermissions({
    required String sessionId,
    bool? allowInput,
    bool? allowClipboard,
    bool? allowFileTransfer,
    bool? allowAudio,
  }) {
    final payload = <String, dynamic>{'session_id': sessionId};
    if (allowInput != null) payload['allow_input'] = allowInput;
    if (allowClipboard != null) payload['allow_clipboard'] = allowClipboard;
    if (allowFileTransfer != null) {
      payload['allow_file_transfer'] = allowFileTransfer;
    }
    if (allowAudio != null) payload['allow_audio'] = allowAudio;
    return _exec('set_incoming_permissions', payload);
  }

  bool sendIncomingChat(String sessionId, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    return _exec('send_incoming_chat', {
      'session_id': sessionId,
      'text': trimmed,
    });
  }
}

final localHostProvider =
    NotifierProvider<LocalHostController, LocalHostStatus>(
      LocalHostController.new,
    );
