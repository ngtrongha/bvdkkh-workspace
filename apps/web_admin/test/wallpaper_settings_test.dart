import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/network/auth_interceptor.dart';
import 'package:bvdkkh_workspace_admin/features/settings/presentation/widgets/wallpaper_settings_card.dart';

class Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
      RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    requests.add(o);
    if (o.uri.path == '/api/wallpaper/image') {
      return ResponseBody.fromBytes(
          base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a4WQAAAAASUVORK5CYII='),
          200);
    }
    return ResponseBody.fromString(
        jsonEncode({
          'data': {'image_url': '/api/wallpaper/image', 'max_width': 0}
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json']
        });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  testWidgets('backend image and automatic width persist', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final adapter = Adapter();
    final client = DioClient(
        baseUrl: 'https://backend.example',
        interceptor: AuthInterceptor(initialToken: 'test'));
    client.dio.httpClientAdapter = adapter;
    getIt.registerSingleton<DioClient>(client);
    addTearDown(() => getIt.reset());
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: WallpaperSettingsCard())));
    await tester.pumpAndSettle();
    expect(
        adapter.requests.any((r) =>
            r.uri.host == 'backend.example' &&
            r.uri.path == '/api/wallpaper/image'),
        isTrue);
    await tester.tap(find.text('Công cụ Định vị Tọa độ Trực quan'));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    expect(tester.widget<Image>(find.byType(Image)).image, isA<MemoryImage>());
    await tester.tap(find.text('Lưu & Áp dụng Toàn viện'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.data['max_width'], 0);
  });
}
