import 'dart:developer' as developer;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

/// Interceptor that ensures NO sensitive data (passwords, tokens, keys)
/// is ever printed to console or logs in plaintext.
/// In Release/Production mode, logging is completely disabled.
class SanitizedLoggerInterceptor extends Interceptor {
  static const Set<String> _sensitiveKeys = {
    'password',
    'pass',
    'token',
    'authorization',
    'secret',
    'serverkey',
    'privatekey',
    'licencekey',
    'access_token',
    'refresh_token',
    'authtoken',
  };

  final bool enabled;

  SanitizedLoggerInterceptor({this.enabled = kDebugMode});

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (!enabled || kReleaseMode) {
      return handler.next(options);
    }

    try {
      final sanitizedHeaders = _sanitizeMap(options.headers);
      developer.log(
        '--> ${options.method.toUpperCase()} ${options.uri.path}',
        name: 'HTTP_SECURE',
      );
      if (sanitizedHeaders.isNotEmpty) {
        developer.log('Headers: $sanitizedHeaders', name: 'HTTP_SECURE');
      }
    } catch (_) {}

    return handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    if (!enabled || kReleaseMode) {
      return handler.next(response);
    }

    try {
      developer.log(
        '<-- ${response.statusCode} ${response.requestOptions.method.toUpperCase()} ${response.requestOptions.uri.path}',
        name: 'HTTP_SECURE',
      );
    } catch (_) {}

    return handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    if (!enabled || kReleaseMode) {
      return handler.next(err);
    }

    try {
      developer.log(
        '<-- ERROR ${err.response?.statusCode ?? 'NETWORK'} ${err.requestOptions.method.toUpperCase()} ${err.requestOptions.uri.path}: ${err.message}',
        name: 'HTTP_SECURE',
        error: err.error,
      );
    } catch (_) {}

    return handler.next(err);
  }

  static dynamic _sanitizeValue(dynamic value, [String? keyName]) {
    if (keyName != null && _isKeySensitive(keyName)) {
      return '***ENCRYPTED/MASKED***';
    }
    if (value is Map) {
      return _sanitizeMap(value);
    } else if (value is List) {
      return value.map((item) => _sanitizeValue(item)).toList();
    }
    return value;
  }

  static Map<String, dynamic> _sanitizeMap(Map dynamicMap) {
    final sanitized = <String, dynamic>{};
    dynamicMap.forEach((key, value) {
      final keyStr = key.toString();
      if (_isKeySensitive(keyStr)) {
        sanitized[keyStr] = '***ENCRYPTED/MASKED***';
      } else {
        sanitized[keyStr] = _sanitizeValue(value, keyStr);
      }
    });
    return sanitized;
  }

  static bool _isKeySensitive(String key) {
    final lower = key.toLowerCase().replaceAll(RegExp(r'[-_]'), '');
    return _sensitiveKeys
        .any((s) => lower.contains(s.replaceAll(RegExp(r'[-_]'), '')));
  }
}
