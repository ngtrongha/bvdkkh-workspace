import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/auth_interceptor.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/features/settings/presentation/widgets/privacy_screen_settings_card.dart';

class _PrivacySettingsAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  Map<String, dynamic>? savedPayload;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final path = options.uri.path;

    if (path == '/admin/settings/privacy-screen' && options.method == 'GET') {
      return _json({
        'code': 200,
        'data': {
          'enabled': true,
          'organization_title': 'Bệnh viện Đa khoa Khánh Hòa',
          'message_template': '{name} đang kết nối hỗ trợ',
          'subtitle': 'Vui lòng chờ trong giây lát.',
          'default_department': 'Tổ CNTT - BVĐKKH',
          'auto_enable_mode': 'manual',
        },
      });
    }

    if (path == '/admin/settings/privacy-screen' && options.method == 'POST') {
      savedPayload = Map<String, dynamic>.from(options.data as Map);
      return _json({
        'code': 200,
        'message': 'Đã lưu',
        'data': savedPayload,
      });
    }

    if (path == '/admin/settings/privacy-screen/reset' &&
        options.method == 'POST') {
      return _json({
        'code': 200,
        'data': {
          'enabled': true,
          'organization_title': 'Bệnh viện Đa khoa Khánh Hòa',
          'message_template':
              '{name} thuộc {department} đang truy cập để sửa lỗi',
          'subtitle': 'Màn hình mặc định.',
          'default_department': 'Tổ CNTT',
          'auto_enable_mode': 'manual',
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
      'PrivacyScreenSettingsCard loads config, updates live preview, and saves',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final adapter = _PrivacySettingsAdapter();
    final dioClient = DioClient(
      baseUrl: 'https://backend.example',
      interceptor: AuthInterceptor(initialToken: 'test'),
    );
    dioClient.dio.httpClientAdapter = adapter;

    getIt.registerSingleton<DioClient>(dioClient);
    addTearDown(() => getIt.reset());

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PrivacyScreenSettingsCard(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Live preview renders loaded template
    expect(find.text('Nguyễn Trọng Hà đang kết nối hỗ trợ'), findsOneWidget);

    // Click {department} token chip to insert placeholder & refresh preview
    await tester.tap(find.text('{department}'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tổ CNTT - BVĐKKH'), findsWidgets);

    // Select auto-enable mode for VIP
    await tester.tap(find.text('Tự động cho máy VIP'));
    await tester.pumpAndSettle();

    // Save
    await tester.tap(find.text('Lưu cấu hình'));
    await tester.pumpAndSettle();

    expect(adapter.savedPayload?['auto_enable_mode'], equals('vip_only'));
    expect(
        adapter.savedPayload?['default_department'], equals('Tổ CNTT - BVĐKKH'));
    expect(
      adapter.savedPayload?['message_template']
          ?.toString()
          .contains('{department}'),
      isTrue,
    );
  });
}
