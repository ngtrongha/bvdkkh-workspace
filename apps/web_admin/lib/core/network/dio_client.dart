// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import 'package:dio/dio.dart';
import 'api_endpoint_interceptor.dart';
import 'api_connection_status.dart';
import 'auth_interceptor.dart';
import 'sanitized_logger_interceptor.dart';

class DioClient {
  final Dio dio;
  final AuthInterceptor authInterceptor;

  DioClient({
    String baseUrl = '',
    AuthInterceptor? interceptor,
  })  : authInterceptor = interceptor ?? AuthInterceptor(),
        dio = Dio(BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 15),
          sendTimeout: const Duration(seconds: 30),
          headers: {'Content-Type': 'application/json'},
        )) {
    if (baseUrl.isEmpty && isHospitalApi(Uri.base)) {
      dio.interceptors.add(ApiEndpointInterceptor(dio));
    }
    dio.interceptors.addAll([
      InterceptorsWrapper(
        onResponse: (response, handler) {
          reportApiConnection(response.requestOptions.uri);
          handler.next(response);
        },
        onError: (error, handler) {
          if (error.type != DioExceptionType.cancel) {
            reportApiConnection(error.requestOptions.uri,
                failed: error.response == null);
          }
          handler.next(error);
        },
      ),
      authInterceptor,
      SanitizedLoggerInterceptor(),
    ]);
    authInterceptor.attachClient(dio);
  }
}
