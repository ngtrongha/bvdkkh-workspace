// Copyright (c) 2026 BVDKKH Workspace. All rights reserved.
// Air-Gapped LAN-only API endpoint interceptor.

import 'package:dio/dio.dart';

const internalApiOrigin = 'https://172.16.3.28';

bool isHospitalApi(Uri uri) {
  if (uri.scheme != 'https' || !uri.hasAuthority) return false;
  if (uri.origin == internalApiOrigin) return true;
  if (Uri.base.hasAuthority &&
      Uri.base.scheme == 'https' &&
      uri.origin == Uri.base.origin) {
    return true;
  }
  return false;
}

class ApiEndpointInterceptor extends Interceptor {
  final Dio _client;

  ApiEndpointInterceptor(this._client);

  String _resolveOrigin() {
    if (Uri.base.hasAuthority &&
        Uri.base.scheme == 'https' &&
        isHospitalApi(Uri.base)) {
      return Uri.base.origin;
    }
    return internalApiOrigin;
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final target = Uri.tryParse(options.path);
    if (target != null && target.hasAuthority && !isHospitalApi(target)) {
      handler.reject(
        DioException(
          requestOptions: options,
          type: DioExceptionType.cancel,
          error: 'Air-Gapped LAN policy blocked external origin: ${target.origin}',
        ),
      );
      return;
    }
    final origin = _resolveOrigin();
    if (target != null && target.hasAuthority) {
      options.path = origin + options.path.substring(target.origin.length);
    }
    options.baseUrl = origin;
    _client.options.baseUrl = origin;
    handler.next(options);
  }
}
