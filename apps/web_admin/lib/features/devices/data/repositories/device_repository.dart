import 'package:dio/dio.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../shared/models/paginated_records.dart';
import '../../../users/data/models/user_model.dart';
import '../models/device_model.dart';

class ActiveDeviceBinding {
  final String userId;
  final String deviceCode;
  final String hostname;
  final bool isOnline;
  final bool isVip;
  final String boundAt;
  final String expiresAt;

  const ActiveDeviceBinding({
    required this.userId,
    required this.deviceCode,
    required this.hostname,
    required this.isOnline,
    required this.isVip,
    required this.boundAt,
    required this.expiresAt,
  });

  factory ActiveDeviceBinding.fromJson(Map<String, dynamic> json) {
    return ActiveDeviceBinding(
      userId: json['user_id']?.toString() ?? '',
      deviceCode: json['device_code']?.toString() ?? '',
      hostname: json['hostname']?.toString() ?? '',
      isOnline: json['is_online'] == true,
      isVip: json['is_vip'] == true,
      boundAt: json['bound_at']?.toString() ?? '',
      expiresAt: json['expires_at']?.toString() ?? '',
    );
  }
}

class DeviceRepository {
  final DioClient _client;

  DeviceRepository(this._client);

  Future<PaginatedRecords<DeviceModel>> getDevices({
    int current = 1,
    int size = 10,
    String? hostname,
    String? deviceCode,
    String? keyword,
    String? groupGuid,
    String? status,
    String? vip,
    String? version,
    String? protocolVersion,
    String? sortBy,
    String? sortOrder,
  }) async {
    final Map<String, dynamic> params = {'current': current, 'size': size};
    final searchKeyword = keyword ?? hostname ?? deviceCode;
    if (searchKeyword != null && searchKeyword.isNotEmpty) {
      params['keyword'] = searchKeyword;
    }
    if (groupGuid != null && groupGuid.isNotEmpty) {
      params['group_guid'] = groupGuid;
    }
    if (status != null && status.isNotEmpty) {
      params['status'] = status;
    }
    if (vip != null && vip.isNotEmpty && vip != 'all') {
      params['vip'] = vip;
    }
    if (version != null && version.isNotEmpty) {
      params['version'] = version;
    }
    if (protocolVersion != null && protocolVersion.isNotEmpty) {
      params['protocol_version'] = protocolVersion;
    }
    if (sortBy != null && sortBy.isNotEmpty) {
      params['sort_by'] = sortBy;
    }
    if (sortOrder != null && sortOrder.isNotEmpty) {
      params['order'] = sortOrder;
    }

    final response =
        await _client.dio.get('/admin/devices/list', queryParameters: params);
    return PaginatedRecords<DeviceModel>.fromResponse(
      response.data,
      (json) => DeviceModel.fromJson(json as Map<String, dynamic>),
      current: current,
      size: size,
    );
  }

  Future<bool> enableDevice(int id) async {
    final response =
        await _client.dio.post('/admin/devices/enable', data: {'id': id});
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<bool> disableDevice(int id) async {
    final response =
        await _client.dio.post('/admin/devices/disable', data: {'id': id});
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<bool> deleteDevices(List<String> deviceIds) async {
    final response = await _client.dio.post(
      '/admin/devices/delete',
      data: {'device_ids': deviceIds},
    );
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  Future<bool> assignGroup(List<String> deviceIds, String groupGuid) async {
    final response = await _client.dio.post(
      '/admin/devices/assign-group',
      data: {
        'device_ids': deviceIds,
        'group_guid': groupGuid,
      },
    );
    final data = response.data as Map<String, dynamic>;
    return data['code'] == 200 || data['code'] == 0;
  }

  /// Fetches active client versions from the server.
  Future<List<String>> getVersions() async {
    try {
      final response = await _client.dio.get('/admin/devices/versions');
      final data = response.data as Map<String, dynamic>;
      final inner = (data['data'] as List?) ?? [];
      return inner
          .map((e) => e is Map
              ? (e['version']?.toString() ?? '').trim()
              : e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Fetches the active bound workstation for a staff `user_id`.
  Future<ActiveDeviceBinding?> getUserActiveDevice(String userId) async {
    final cleanUser = userId.trim();
    if (cleanUser.isEmpty) return null;
    try {
      final response =
          await _client.dio.get('/api/v1/users/$cleanUser/active-device');
      final data = response.data;
      if (data is Map<String, dynamic>) {
        final inner = (data['data'] as Map<String, dynamic>?) ?? data;
        if ((inner['device_code']?.toString() ?? '').isNotEmpty) {
          return ActiveDeviceBinding.fromJson(inner);
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Sets the VIP flag on a managed device via the unified Workspace API.
  Future<bool> setDeviceVip(String deviceCode, bool isVip) async {
    final cleanId = deviceCode.replaceAll(' ', '').trim();
    try {
      final response = await _client.dio.put(
        '/api/v1/admin/devices/$cleanId/vip',
        data: {'is_vip': isVip},
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Grants a staff UUID access to a VIP device.
  Future<bool> grantVipAccess(String deviceCode, String userId) async {
    final cleanId = deviceCode.replaceAll(' ', '').trim();
    final cleanUser = userId.trim();
    try {
      final response = await _client.dio.post(
        '/api/v1/admin/devices/$cleanId/vip-access/$cleanUser',
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Revokes a staff UUID's access to a VIP device.
  Future<bool> revokeVipAccess(String deviceCode, String userId) async {
    final cleanId = deviceCode.replaceAll(' ', '').trim();
    final cleanUser = userId.trim();
    try {
      final response = await _client.dio.delete(
        '/api/v1/admin/devices/$cleanId/vip-access/$cleanUser',
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Requests a short-lived Ed25519 JWT relay session token from `workspace_server`.
  Future<Map<String, dynamic>> requestSessionToken(
    String deviceCode, {
    String mode = 'desktop',
  }) async {
    final cleanId = deviceCode.replaceAll(' ', '').trim();
    final normalizedMode = switch (mode.trim().toLowerCase()) {
      'file' || 'file_transfer' => 'file',
      'view_only' => 'view_only',
      _ => 'desktop',
    };
    try {
      final response = await _client.dio.post(
        '/api/v1/remote/session-token',
        data: {
          'target': {
            'kind': 'device_code',
            'device_code': cleanId,
          },
          'mode': normalizedMode,
        },
      );
      final data = response.data as Map<String, dynamic>;
      final code = data['code'];
      final msg = (data['message'] ?? data['error'] ?? '').toString().trim();
      if (code != null && code != 200 && code != 0) {
        return {
          'denied': true,
          'status_code': code is int ? code : null,
          'error': msg.isNotEmpty ? msg : 'Không thể cấp token phiên kết nối',
          'message': msg.isNotEmpty ? msg : 'Không thể cấp token phiên kết nối',
          'session_token': null,
        };
      }
      final inner = (data['data'] is Map)
          ? Map<String, dynamic>.from(data['data'] as Map)
          : data;
      final token =
          (inner['relay_token'] ?? inner['session_token'])?.toString().trim() ??
              '';
      if (token.isEmpty) {
        return {
          'denied': true,
          'status_code': 500,
          'error': 'Phản hồi thiếu relay_token',
          'message': 'Phản hồi thiếu relay_token',
          'session_token': null,
        };
      }
      final relayWsUrl = inner['relay_ws_url']?.toString().trim() ?? '';
      final endpoints = inner['endpoints'] is Map
          ? Map<String, dynamic>.from(inner['endpoints'] as Map)
          : (relayWsUrl.isNotEmpty
              ? <String, dynamic>{'lan_ws': relayWsUrl}
              : <String, dynamic>{});
      final expiresAt = (inner['expires_at'] as num?)?.toInt() ??
          (inner['expires_in_seconds'] is num
              ? (DateTime.now().millisecondsSinceEpoch ~/ 1000) +
                  (inner['expires_in_seconds'] as num).toInt()
              : null);
      final isVip = inner['is_vip_target'] == true || inner['is_vip'] == true;
      final autoAuthAllowed = inner['auto_auth_allowed'] is bool
          ? inner['auto_auth_allowed'] as bool
          : true;
      return {
        'denied': false,
        'session_id': inner['session_id']?.toString(),
        'session_token': token,
        'relay_token': token,
        'relay_ws_url': relayWsUrl,
        'expires_at': expiresAt,
        'target_device_code':
            inner['target_device_code']?.toString() ?? cleanId,
        'is_vip': isVip,
        'auto_auth_allowed': autoAuthAllowed,
        'device_password': inner['device_password']?.toString(),
        'endpoints': endpoints,
      };
    } catch (e) {
      int? statusCode;
      String? serverMsg;
      if (e is DioException) {
        statusCode = e.response?.statusCode;
        final body = e.response?.data;
        if (body is Map) {
          final nestedError = body['error'];
          if (nestedError is Map) {
            serverMsg = nestedError['message']?.toString().trim();
          } else {
            serverMsg = (body['message'] ?? nestedError)?.toString().trim();
          }
        }
      }
      final fallbackMsg = statusCode == 403
          ? 'Bạn không có quyền điều khiển thiết bị này'
          : statusCode == 401
              ? 'Phiên đăng nhập đã hết hạn, vui lòng đăng nhập lại'
              : statusCode == 404
                  ? 'Không tìm thấy thiết bị trên máy chủ'
                  : 'Không thể khởi tạo phiên kết nối từ máy chủ';
      final effectiveMsg = (serverMsg != null && serverMsg.isNotEmpty)
          ? serverMsg
          : fallbackMsg;
      return {
        'denied': true,
        'status_code': statusCode,
        'error': effectiveMsg,
        'message': effectiveMsg,
        'session_token': null,
      };
    }
  }

  /// Fetches VIP status and list of authorized user IDs
  Future<Map<String, dynamic>> getVipAccess(String deviceCode) async {
    try {
      final cleanId = deviceCode.replaceAll(' ', '');
      final response =
          await _client.dio.get('/admin/devices/$cleanId/vip-access');
      final data = response.data as Map<String, dynamic>;
      final inner = (data['data'] as Map<String, dynamic>?) ?? data;
      final rawUserIds = inner['user_ids'] as List<dynamic>? ?? [];
      final rawSelectedUsers = inner['selected_users'] as List<dynamic>? ?? [];
      final selectedUsers = rawSelectedUsers
          .whereType<Map<String, dynamic>>()
          .map(UserModel.fromJson)
          .toList();
      return {
        'is_vip': inner['is_vip'] == true,
        'user_ids': rawUserIds
            .map((e) => int.tryParse(e.toString()) ?? 0)
            .where((e) => e > 0)
            .toList(),
        'selected_users': selectedUsers,
      };
    } catch (_) {
      return {
        'is_vip': false,
        'user_ids': <int>[],
        'selected_users': <UserModel>[],
      };
    }
  }

  /// Sets VIP status and list of authorized user IDs
  Future<bool> setVipAccess(
    String deviceCode, {
    required bool isVip,
    required List<int> userIds,
  }) async {
    try {
      final cleanId = deviceCode.replaceAll(' ', '');
      final response = await _client.dio.post(
        '/admin/devices/$cleanId/vip-access',
        data: {
          'is_vip': isVip,
          'user_ids': userIds,
        },
      );
      final data = response.data as Map<String, dynamic>;
      return data['code'] == 200 || data['code'] == 0;
    } catch (_) {
      return false;
    }
  }

  /// Checks server privacy-screen policy for auto-enabling curtain on connect.
  Future<bool> shouldAutoEnablePrivacyMode(String deviceCode) async {
    try {
      final cleanId = deviceCode.replaceAll(' ', '').trim();
      final response = await _client.dio.get(
        '/api/privacy-screen',
        queryParameters: {'device_id': cleanId},
      );
      final data = response.data as Map<String, dynamic>;
      final inner = (data['data'] as Map<String, dynamic>?) ?? data;
      final enabled = inner['enabled'] != false;
      if (!enabled) return false;
      final mode = inner['auto_enable_mode']?.toString() ?? 'manual';
      if (mode == 'all') return true;
      if (mode == 'vip_only') return inner['device_is_vip'] == true;
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Updates device note/memo.
  Future<bool> updateNote(String deviceCode, String note) async {
    try {
      final cleanId = deviceCode.replaceAll(' ', '');
      final response = await _client.dio.post(
        '/admin/devices/update-note',
        data: {'device_code': cleanId, 'note': note},
      );
      final data = response.data as Map<String, dynamic>;
      return data['code'] == 200 || data['code'] == 0;
    } catch (_) {
      return false;
    }
  }

  /// Sends a Wake-on-LAN magic packet to wake up a remote device.
  Future<Map<String, dynamic>> wakeOnLan(String deviceCode,
      {String? customMac}) async {
    try {
      final cleanId = deviceCode.replaceAll(' ', '');
      final data = <String, dynamic>{};
      if (customMac != null && customMac.trim().isNotEmpty) {
        data['custom_mac'] = customMac.trim();
      }
      final response = await _client.dio.post(
        '/admin/devices/$cleanId/wol',
        data: data,
      );
      final respData = response.data as Map<String, dynamic>;
      final bool success = respData['code'] == 200 || respData['code'] == 0;
      final inner = (respData['data'] as Map<String, dynamic>?) ?? {};
      return {
        'success': success,
        'message': respData['msg']?.toString() ?? 'WOL packet broadcasted',
        'macs':
            (inner['macs'] as List?)?.map((e) => e.toString()).toList() ?? [],
        'sentCount': inner['sent_count'] as int? ?? (success ? 1 : 0),
      };
    } catch (e) {
      return {
        'success': false,
        'message': e.toString(),
        'macs': <String>[],
        'sentCount': 0,
      };
    }
  }

  /// Sends Bulk Wake-on-LAN magic packets for multiple device IDs.
  Future<Map<String, dynamic>> bulkWakeOnLan(List<String> deviceIds) async {
    try {
      final cleanIds = deviceIds.map((id) => id.replaceAll(' ', '')).toList();
      final response = await _client.dio.post(
        '/admin/devices/bulk-wol',
        data: {'device_ids': cleanIds},
      );
      final respData = response.data as Map<String, dynamic>;
      final bool success = respData['code'] == 200 || respData['code'] == 0;
      final inner = (respData['data'] as Map<String, dynamic>?) ?? {};
      return {
        'success': success,
        'message':
            respData['msg']?.toString() ?? 'Bulk WOL packets broadcasted',
        'deviceCount': inner['device_count'] as int? ?? 0,
        'macCount': inner['mac_count'] as int? ?? 0,
        'sentCount': inner['sent_count'] as int? ?? 0,
      };
    } catch (e) {
      return {
        'success': false,
        'message': e.toString(),
        'sentCount': 0,
      };
    }
  }

  /// Sends a remote power action (shutdown / restart) to an online device.
  Future<Map<String, dynamic>> sendPowerAction(
      String deviceCode, String action) async {
    try {
      final cleanId = deviceCode.replaceAll(' ', '');
      final response = await _client.dio.post(
        '/admin/devices/$cleanId/power',
        data: {'action': action},
      );
      final respData = response.data as Map<String, dynamic>;
      final bool success = respData['code'] == 200 || respData['code'] == 0;
      return {
        'success': success,
        'message': respData['msg']?.toString() ?? 'Lệnh nguồn đã được gửi',
      };
    } catch (e) {
      return {
        'success': false,
        'message': e.toString(),
      };
    }
  }
}
