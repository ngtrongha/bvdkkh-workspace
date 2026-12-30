// Copyright (c) 2026 BVDKKH Workspace. All rights reserved.

import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/core/network/api_endpoint_interceptor.dart';
import 'package:bvdkkh_workspace_admin/core/network/auth_interceptor.dart';
import 'package:bvdkkh_workspace_admin/core/network/api_connection_status.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';

class _Adapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions) respond;
  _Adapter(this.respond);
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      respond(options);
  @override
  void close({bool force = false}) {}
}

void main() {
  test('allows only HTTPS internal LAN origin and blocks external origins', () {
    expect(internalApiOrigin, startsWith('https://'));
    expect(isHospitalApi(Uri.parse('file:///app/')), isFalse);
    expect(isHospitalApi(Uri.parse('http://172.16.3.28:21114')), isFalse);
    expect(isHospitalApi(Uri.parse('https://external.example')), isFalse);
    expect(isHospitalApi(Uri.parse(internalApiOrigin)), isTrue);
  });

  test('Dio reports LAN origin and attaches Bearer token', () async {
    final api = DioClient(
      baseUrl: internalApiOrigin,
      interceptor: AuthInterceptor(initialToken: 'test-token'),
    );
    addTearDown(() {
      api.dio.close(force: true);
      apiConnectionStatus.value = (origin: null, failed: false);
    });
    String? seenAuth;
    api.dio.httpClientAdapter = _Adapter((request) async {
      seenAuth = request.headers['Authorization']?.toString();
      return ResponseBody.fromString('{}', 200);
    });
    await api.dio.get('/admin/devices?token=private');
    expect(
      apiConnectionStatus.value,
      (origin: internalApiOrigin, failed: false),
    );
    expect(seenAuth, 'Bearer test-token');
  });

  test('ApiEndpointInterceptor blocks external origins fail-closed', () async {
    final client = Dio();
    addTearDown(() => client.close(force: true));
    client.interceptors.add(ApiEndpointInterceptor(client));
    client.httpClientAdapter = _Adapter(
      (_) async => ResponseBody.fromString('{}', 200),
    );

    await client.get('/admin/devices');
    expect(client.options.baseUrl, internalApiOrigin);

    await expectLater(
      client.get('https://untrusted.example/admin/users'),
      throwsA(isA<DioException>()),
    );
  });
}
