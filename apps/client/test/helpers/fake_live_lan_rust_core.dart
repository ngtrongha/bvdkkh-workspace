import 'dart:convert';
import 'dart:typed_data';

import 'package:bvdkkh_workspace/data/remote/rust_core_service.dart';

/// In-memory test fake simulating the live Rust `workspace_server` HTTP API.
final class FakeLiveLanRustCoreService extends DartFallbackRustCoreService {
  FakeLiveLanRustCoreService({
    this.serverReachable = true,
    this.adminUsers = const <Map<String, dynamic>>[],
    this.adminDepartments = const <Map<String, dynamic>>[],
    this.adminPositions = const <Map<String, dynamic>>[],
    this.auditItems = const <Map<String, dynamic>>[],
    List<Map<String, dynamic>>? conversations,
    List<Map<String, dynamic>>? orgDepartments,
    List<Map<String, dynamic>>? orgStaff,
    List<Map<String, dynamic>>? docFolders,
    List<Map<String, dynamic>>? docFiles,
  }) : conversations = conversations ?? _defaultConversations,
       orgDepartments = orgDepartments ?? _defaultOrgDepartments,
       orgStaff = orgStaff ?? _defaultOrgStaff,
       _docFolders = List<Map<String, dynamic>>.from(docFolders ?? const []),
       _docFiles = List<Map<String, dynamic>>.from(docFiles ?? const []);

  final bool serverReachable;
  final List<Map<String, dynamic>> adminUsers;
  final List<Map<String, dynamic>> adminDepartments;
  final List<Map<String, dynamic>> adminPositions;
  final List<Map<String, dynamic>> auditItems;
  final List<Map<String, dynamic>> conversations;
  final List<Map<String, dynamic>> orgDepartments;
  final List<Map<String, dynamic>> orgStaff;
  final List<Map<String, dynamic>> _docFolders;
  final List<Map<String, dynamic>> _docFiles;
  int _nextFolderSeq = 1;

  final List<String> requestedPaths = <String>[];
  String _lastEmployeeCode = 'ADMIN001';
  int _avatarVersion = 0;

  static const List<Map<String, dynamic>> _defaultOrgDepartments = [
    {
      'id': 'dept-cc',
      'code': 'CC',
      'name': 'Khoa Cấp cứu',
      'sort_order': 1,
      'unit_type': 'khoa',
      'description': 'Tiếp nhận cấp cứu 24/7',
      'is_active': true,
      'staff_count': 1,
    },
    {
      'id': 'dept-noi',
      'code': 'NOI',
      'name': 'Khoa Nội Tổng hợp',
      'sort_order': 2,
      'unit_type': 'khoa',
      'description': 'Điều trị nội khoa',
      'is_active': true,
      'staff_count': 0,
    },
    {
      'id': 'dept-cntt',
      'code': 'CNTT',
      'name': 'Phòng Công nghệ Thông tin',
      'sort_order': 3,
      'unit_type': 'phong',
      'description': 'Quản trị hệ thống LAN',
      'is_active': true,
      'staff_count': 1,
    },
  ];

  static const List<Map<String, dynamic>> _defaultOrgStaff = [
    {
      'id': 'u-bs-1',
      'employee_code': 'BS0012',
      'full_name': 'BS. Nguyễn Lan Anh',
      'title': 'Phó trưởng khoa Cấp cứu',
      'department_id': 'dept-cc',
      'role': 'department_head',
      'presence': 'on_duty',
      'avatar_version': 0,
    },
    {
      'id': 'u-admin',
      'employee_code': 'ADMIN001',
      'full_name': 'Quản trị viên Hệ thống',
      'title': 'Trưởng phòng CNTT',
      'department_id': 'dept-cntt',
      'role': 'admin',
      'presence': 'online',
      'avatar_version': 0,
    },
  ];

  static const List<Map<String, dynamic>> _defaultConversations = [
    {
      'id': 'conv-cc',
      'conv_type': 'department',
      'title': 'Khoa Cấp cứu — Trực 24/7',
      'department_id': 'dept-cc',
      'is_e2ee': false,
      'last_seq_id': 1,
      'unread_count': 0,
      'last_message_preview': 'Sẵn sàng trực ca.',
    },
    {
      'id': 'conv-noi',
      'conv_type': 'group',
      'title': 'Giao ban Khoa Nội Tổng hợp',
      'department_id': 'dept-noi',
      'is_e2ee': false,
      'last_seq_id': 1,
      'unread_count': 0,
      'last_message_preview': 'Lịch giao ban 7h30.',
    },
    {
      'id': 'conv-secret',
      'conv_type': 'secret_e2ee',
      'title': 'BS.CKII Trần Minh Quân (Bí mật)',
      'is_e2ee': true,
      'last_seq_id': 1,
      'unread_count': 0,
      'last_message_preview': 'Trao đổi bảo mật.',
    },
  ];

  static const List<String> _allPermissions = <String>[
    'manage_users',
    'manage_departments',
    'manage_positions',
    'view_audit_logs',
    'broadcast_all_hospital',
    'create_department_room',
    'create_group_chat',
    'send_urgent_alert',
    'view_all_users',
    'devices:control',
    'devices:view',
    'devices:vip_access',
  ];

  Map<String, dynamic> _authPayloadFor(String employeeCode) {
    final normalized = employeeCode.trim().toUpperCase();
    final isAdmin = normalized.startsWith('ADMIN');
    return <String, dynamic>{
      'access_token': 'test-access-$normalized',
      'refresh_token': 'test-refresh-$normalized',
      'user_id': 'u-$normalized',
      'id': 'u-$normalized',
      'employee_code': normalized,
      'full_name': isAdmin ? 'Quản trị viên Hệ thống' : 'Nhân viên Kiểm thử',
      'title': isAdmin ? 'Trưởng phòng CNTT' : 'Bác sĩ điều trị',
      'department_id': isAdmin ? 'dept-cntt' : 'dept-cc',
      'role': isAdmin ? 'admin' : 'doctor',
      'presence': 'online',
      'position_id': isAdmin ? 'pos-admin' : 'pos-doctor',
      'position_name': isAdmin ? 'Quản trị viên CNTT' : 'Bác sĩ',
      'avatar_version': _avatarVersion,
      'permissions': isAdmin
          ? _allPermissions
          : const <String>['create_group_chat', 'send_urgent_alert'],
      'effective_visibility_scope':
          isAdmin ? 'all_hospital' : 'same_department',
      'visible_department_ids': const <String>[],
    };
  }

  LanHttpResult _json(int statusCode, Object body) => LanHttpResult(
    statusCode: statusCode,
    body: jsonEncode(body),
  );

  @override
  Future<LanHttpResult> lanHttpRequest({
    required String method,
    required String url,
    String? bearerToken,
    String? bodyJson,
    Uint8List? pinnedCaPem,
  }) async {
    final uri = Uri.parse(url);
    final path = uri.path;
    requestedPaths.add('$method $path');

    if (!serverReachable) {
      throw Exception('Simulated unreachable LAN server: $url');
    }

    if (method == 'GET' && path == '/api/v1/health') {
      return _json(200, const {'status': 'ok', 'version': '1.0.0'});
    }

    if (method == 'POST' && path == '/api/v1/auth/login') {
      final decoded = bodyJson == null
          ? const <String, dynamic>{}
          : jsonDecode(bodyJson) as Map<String, dynamic>;
      _lastEmployeeCode =
          (decoded['employee_code'] as String? ?? 'ADMIN001').toUpperCase();
      return _json(200, _authPayloadFor(_lastEmployeeCode));
    }

    if (method == 'POST' && path == '/api/v1/auth/activate') {
      final decoded = bodyJson == null
          ? const <String, dynamic>{}
          : jsonDecode(bodyJson) as Map<String, dynamic>;
      _lastEmployeeCode =
          (decoded['employee_code'] as String? ?? 'NV0001').toUpperCase();
      return _json(200, _authPayloadFor(_lastEmployeeCode));
    }

    if (method == 'POST' && path == '/api/v1/auth/refresh') {
      return _json(200, _authPayloadFor(_lastEmployeeCode));
    }

    if (method == 'GET' && path == '/api/v1/auth/me') {
      if (bearerToken != null && bearerToken.startsWith('test-access-')) {
        _lastEmployeeCode = bearerToken.substring('test-access-'.length);
      }
      return _json(200, _authPayloadFor(_lastEmployeeCode));
    }

    if (method == 'POST' && path == '/api/v1/auth/logout') {
      return _json(200, const {'ok': true});
    }

    if (method == 'PUT' && path == '/api/v1/users/me/avatar') {
      _avatarVersion++;
      return _json(200, <String, dynamic>{
        'user_id': 'u-$_lastEmployeeCode',
        'avatar_version': _avatarVersion,
        'mime_type': 'image/png',
        'size_bytes': 68,
      });
    }

    if (method == 'DELETE' && path == '/api/v1/users/me/avatar') {
      _avatarVersion = 0;
      return _json(200, const {'ok': true});
    }

    if (method == 'POST' && path == '/api/v1/sessions/bind-device') {
      return _json(200, const {'ok': true});
    }

    if (method == 'GET' && path == '/api/v1/org/departments') {
      return _json(200, orgDepartments);
    }

    if (method == 'GET' && path == '/api/v1/org/staff') {
      return _json(200, orgStaff);
    }

    if (method == 'GET' && path == '/api/v1/conversations') {
      return _json(200, conversations);
    }

    if (method == 'GET' &&
        path.startsWith('/api/v1/conversations/') &&
        path.endsWith('/messages')) {
      return _json(200, const <Object>[]);
    }

    if (method == 'GET' && path == '/api/v1/calls/history') {
      return _json(200, const <Object>[]);
    }

    if (method == 'GET' && path == '/api/v1/documents') {
      final used = _docFiles.fold<int>(
        0,
        (sum, d) => sum + ((d['size_bytes'] as num?)?.toInt() ?? 0),
      );
      return _json(200, <String, dynamic>{
        'quota': <String, int>{
          'used_bytes': used,
          'quota_bytes': 100 * 1024 * 1024,
          'file_count': _docFiles.length,
          'folder_count': _docFolders.length,
        },
        'folders': _docFolders,
        'documents': _docFiles,
      });
    }

    if (method == 'POST' && path == '/api/v1/documents/folders') {
      final decoded = bodyJson == null
          ? const <String, dynamic>{}
          : jsonDecode(bodyJson) as Map<String, dynamic>;
      final now = DateTime.now().toUtc().toIso8601String();
      final created = <String, dynamic>{
        'id': 'doc-folder-new-${_nextFolderSeq++}',
        'parent_id': decoded['parent_id'],
        'name': decoded['name'] ?? '',
        'created_at': now,
        'updated_at': now,
      };
      _docFolders.add(created);
      return _json(200, created);
    }

    if (method == 'GET' && path == '/api/v1/admin/users') {
      return _json(200, adminUsers);
    }

    if (method == 'GET' && path == '/api/v1/admin/departments') {
      return _json(200, adminDepartments);
    }

    if (method == 'GET' && path == '/api/v1/admin/positions') {
      return _json(200, adminPositions);
    }

    if (method == 'GET' && path == '/api/v1/admin/audit-logs/search') {
      final critical24h = auditItems
          .where((e) => e['severity'] == 'critical')
          .length;
      final warning24h = auditItems
          .where((e) => e['severity'] == 'warning')
          .length;
      final failure24h = auditItems
          .where((e) => e['outcome'] != null && e['outcome'] != 'success')
          .length;
      return _json(200, <String, dynamic>{
        'items': auditItems,
        'total': auditItems.length,
        'limit': 50,
        'offset': 0,
        'has_more': false,
        'summary': <String, int>{
          'total_24h': auditItems.length,
          'critical_24h': critical24h,
          'warning_24h': warning24h,
          'failure_24h': failure24h,
        },
      });
    }

    if (method == 'GET' && path == '/api/v1/admin/audit-logs/verify') {
      return _json(200, <String, dynamic>{
        'valid': true,
        'checked_count': auditItems.length,
        'legacy_count': 0,
        'latest_seq': auditItems.length,
        'latest_hash': 'test-hash-latest',
        'message':
            'Chuỗi băm SHA-256 toàn vẹn (${auditItems.length} bản ghi).',
      });
    }

    return _json(200, const <String, dynamic>{});
  }
}
