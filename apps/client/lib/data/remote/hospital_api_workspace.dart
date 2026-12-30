part of 'hospital_api_client.dart';

class RemoteSessionIssuedPayload {
  const RemoteSessionIssuedPayload({
    required this.sessionId,
    required this.relayToken,
    required this.relayWsUrl,
    required this.targetDeviceCode,
    required this.isVipTarget,
    this.activeTargetUserId,
    this.devicePassword,
  });

  final String sessionId;
  final String relayToken;
  final String relayWsUrl;
  final String targetDeviceCode;
  final bool isVipTarget;
  final String? activeTargetUserId;
  final String? devicePassword;
}

class DeviceCredentialPayload {
  const DeviceCredentialPayload({
    required this.deviceCode,
    required this.hostname,
    required this.ipAddress,
    this.password,
    required this.isVip,
  });

  final String deviceCode;
  final String hostname;
  final String ipAddress;
  final String? password;
  final bool isVip;
}

mixin _HospitalApiWorkspaceMixin on _HospitalApiClientBase {
  Future<Map<String, dynamic>> bindDevice({
    required String baseUrl,
    required String accessToken,
    required String signedBindingJson,
  }) async {
    return _callJsonObject(
      method: 'POST',
      baseUrl: baseUrl,
      path: '/api/v1/sessions/bind-device',
      bearerToken: accessToken,
      body: jsonDecode(signedBindingJson) as Map<String, dynamic>,
    );
  }

  Future<void> unbindDevice({
    required String baseUrl,
    required String accessToken,
    required String deviceCode,
    required String clientDeviceId,
  }) async {
    await _callJsonObject(
      method: 'POST',
      baseUrl: baseUrl,
      path: '/api/v1/sessions/unbind-device',
      bearerToken: accessToken,
      body: {
        'device_code': deviceCode,
        'client_device_id': clientDeviceId,
      },
    );
  }

  Future<Map<String, dynamic>?> fetchUserActiveDevice({
    required String baseUrl,
    required String accessToken,
    required String userId,
  }) async {
    try {
      return await _callJsonObject(
        method: 'GET',
        baseUrl: baseUrl,
        path: '/api/v1/users/$userId/active-device',
        bearerToken: accessToken,
      );
    } on HospitalApiException catch (err) {
      if (err.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<RemoteSessionIssuedPayload> requestRemoteSessionToken({
    required String baseUrl,
    required String accessToken,
    String? deviceCode,
    String? userId,
    String mode = 'desktop',
    int? supportTicketId,
  }) async {
    final target = (userId != null && userId.isNotEmpty)
        ? <String, dynamic>{'kind': 'user_id', 'user_id': userId}
        : <String, dynamic>{
            'kind': 'device_code',
            'device_code': deviceCode ?? '',
          };
    final body = <String, dynamic>{
      'target': target,
      'mode': mode,
      'support_ticket_id': ?supportTicketId,
    };
    final map = await _callJsonObject(
      method: 'POST',
      baseUrl: baseUrl,
      path: '/api/v1/remote/session-token',
      bearerToken: accessToken,
      body: body,
    );
    return RemoteSessionIssuedPayload(
      sessionId: map['session_id'] as String? ?? '',
      relayToken: map['relay_token'] as String? ?? '',
      relayWsUrl: map['relay_ws_url'] as String? ?? '',
      targetDeviceCode: map['target_device_code'] as String? ?? '',
      isVipTarget: map['is_vip_target'] as bool? ?? false,
      activeTargetUserId: map['active_target_user_id'] as String?,
      devicePassword: map['device_password'] as String?,
    );
  }

  Future<DeviceCredentialPayload?> fetchDeviceCredential({
    required String baseUrl,
    required String accessToken,
    String? deviceCode,
    String? ipAddress,
  }) async {
    final cleanCode = deviceCode?.trim() ?? '';
    final cleanIp = ipAddress?.trim() ?? '';
    if (cleanCode.isEmpty && cleanIp.isEmpty) return null;
    try {
      final map = await _callJsonObject(
        method: 'POST',
        baseUrl: baseUrl,
        path: '/api/v1/remote/device-credential',
        bearerToken: accessToken,
        body: {
          if (cleanCode.isNotEmpty) 'device_code': cleanCode,
          if (cleanIp.isNotEmpty) 'ip_address': cleanIp,
        },
      );
      return DeviceCredentialPayload(
        deviceCode: map['device_code'] as String? ?? '',
        hostname: map['hostname'] as String? ?? '',
        ipAddress: map['ip_address'] as String? ?? '',
        password: map['password'] as String?,
        isVip: map['is_vip'] as bool? ?? false,
      );
    } on HospitalApiException catch (err) {
      if (err.statusCode == 404 || err.statusCode == 403) return null;
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> listManagedDevices({
    required String baseUrl,
    required String accessToken,
    String query = '',
  }) async {
    final qs = query.trim().isEmpty
        ? ''
        : '?q=${Uri.encodeQueryComponent(query.trim())}';
    final map = await _callJsonObject(
      method: 'GET',
      baseUrl: baseUrl,
      path: '/admin/devices/list$qs',
      bearerToken: accessToken,
    );
    final data = map['data'];
    if (data is Map<String, dynamic> && data['list'] is List) {
      return (data['list'] as List)
          .whereType<Map<String, dynamic>>()
          .toList();
    }
    if (data is List) {
      return data.whereType<Map<String, dynamic>>().toList();
    }
    return const [];
  }

  Future<Map<String, dynamic>> submitSupportTicket({
    required String baseUrl,
    String? accessToken,
    required String deviceCode,
    required String hostname,
    required String category,
    required String priority,
    required String description,
    String contactPhone = '',
  }) async {
    return _callJsonObject(
      method: 'POST',
      baseUrl: baseUrl,
      path: '/api/support/ticket',
      bearerToken: accessToken,
      body: {
        'device_code': deviceCode,
        'hostname': hostname,
        'category': category,
        'priority': priority,
        'description': description,
        'contact_phone': contactPhone,
      },
    );
  }

  Future<List<Map<String, dynamic>>> listSupportTickets({
    required String baseUrl,
    required String accessToken,
  }) async {
    final map = await _callJsonObject(
      method: 'GET',
      baseUrl: baseUrl,
      path: '/admin/support/tickets',
      bearerToken: accessToken,
    );
    final data = map['data'];
    if (data is Map<String, dynamic> && data['list'] is List) {
      return (data['list'] as List)
          .whereType<Map<String, dynamic>>()
          .toList();
    }
    return const [];
  }
}
