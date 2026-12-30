import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/auth_interceptor.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/models/device_model.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/repositories/device_repository.dart';
import 'package:bvdkkh_workspace_admin/features/devices/presentation/widgets/vip_access_section.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/repositories/user_repository.dart';

class _VipTestAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  Map<String, dynamic>? lastSavedBody;

  final List<Map<String, dynamic>> _allUsers = List.generate(15, (index) {
    final id = index + 1;
    return {
      'id': id,
      'username': id == 1 ? 'admin' : 'ktv_$id',
      'name': id == 1 ? 'Quản trị gốc' : 'Kỹ thuật viên $id',
      'email': 'ktv$id@bvkhanhhoa.vn',
      'department': id <= 5 ? 'Tổ CNTT' : 'Phòng Hành chính',
      'note': '',
      'licensed_devices': 0,
      'login_verify': 'access_token',
      'tfa_secret': '',
      'status': 1,
      'is_admin': id <= 5,
      'is_super_admin': id == 1,
      'created_at': '2026-01-01 00:00:00',
    };
  });

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final path = options.uri.path;

    if (path == '/admin/devices/123456/vip-access' &&
        options.method == 'GET') {
      return _json({
        'code': 200,
        'data': {
          'is_vip': true,
          'user_ids': [12],
          'selected_users': [_allUsers[11]], // id=12 on page 2
          'device_code': '123456',
        },
      });
    }

    if (path == '/admin/devices/123456/vip-access' &&
        options.method == 'POST') {
      lastSavedBody = Map<String, dynamic>.from(options.data as Map);
      return _json({'code': 200, 'message': 'ok'});
    }

    if (path == '/admin/users/list') {
      final page =
          int.tryParse(options.queryParameters['current']?.toString() ?? '1') ??
              1;
      final size =
          int.tryParse(options.queryParameters['size']?.toString() ?? '10') ??
              10;
      final keyword =
          (options.queryParameters['keyword']?.toString() ?? '').toLowerCase();

      final filtered = _allUsers.where((u) {
        if (keyword.isEmpty) return true;
        return u['username'].toString().toLowerCase().contains(keyword) ||
            u['name'].toString().toLowerCase().contains(keyword) ||
            u['department'].toString().toLowerCase().contains(keyword);
      }).toList();

      final start = (page - 1) * size;
      final end = (start + size).clamp(0, filtered.length);
      final records =
          start >= filtered.length ? <Map<String, dynamic>>[] : filtered.sublist(start, end);

      return _json({
        'code': 200,
        'data': {
          'total': filtered.length,
          'records': records,
          'current': page,
          'size': size,
        },
      });
    }

    return _json({'code': 200, 'data': {}});
  }

  ResponseBody _json(Map<String, dynamic> body) {
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  testWidgets(
      'VipAccessSection supports search, pagination, and cross-page selection',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final adapter = _VipTestAdapter();
    final dioClient = DioClient(
      baseUrl: 'https://backend.example',
      interceptor: AuthInterceptor(initialToken: 'test-token'),
    );
    dioClient.dio.httpClientAdapter = adapter;

    getIt.registerSingleton<DioClient>(dioClient);
    getIt.registerSingleton<DeviceRepository>(DeviceRepository(dioClient));
    getIt.registerSingleton<UserRepository>(UserRepository(dioClient));
    addTearDown(() => getIt.reset());

    var savedCount = 0;
    final device = DeviceModel.fromJson(const {
      'id': 1,
      'device_code': '123456',
      'hostname': 'PC-VIP-01',
      'os': 'Windows 11',
      'is_online': true,
      'is_vip': true,
      'is_accessible': true,
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 720,
            height: 600,
            child: VipAccessSection(
              device: device,
              isCurrentUserSuperAdmin: true,
              onSaved: () => savedCount++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Summary shows pre-selected user #12 from page 2
    expect(find.textContaining('Đã cấp quyền (1 người được chọn)'), findsOneWidget);
    expect(find.text('Kỹ thuật viên 12 (@ktv_12)'), findsOneWidget);
    expect(find.text('Trang 1 / 2'), findsOneWidget);

    // Select user #2 on page 1
    await tester.tap(find.text('Kỹ thuật viên 2'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Đã cấp quyền (2 người được chọn)'), findsOneWidget);

    // Move to page 2 -> selection count (2) remains intact and user #12 is visible & checked
    await tester.ensureVisible(find.text('Sau'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sau'));
    await tester.pumpAndSettle();
    expect(find.text('Trang 2 / 2'), findsOneWidget);
    expect(find.textContaining('Đã cấp quyền (2 người được chọn)'), findsOneWidget);
    expect(find.text('Kỹ thuật viên 12'), findsOneWidget);

    // Search for ktv_14
    await tester.ensureVisible(find.byType(TextField));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ktv_14');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    expect(
      adapter.requests.any((r) =>
          r.uri.path == '/admin/users/list' &&
          r.queryParameters['keyword'] == 'ktv_14'),
      isTrue,
    );
    expect(find.text('Kỹ thuật viên 14'), findsOneWidget);

    // Save sends both page-1 (#2) and page-2 (#12) IDs
    await tester.ensureVisible(find.text('Lưu phân quyền VIP'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lưu phân quyền VIP'));
    await tester.pumpAndSettle();

    expect(savedCount, 1);
    expect(adapter.lastSavedBody?['is_vip'], isTrue);
    expect(adapter.lastSavedBody?['user_ids'], equals([2, 12]));
  });
}
