import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../di/injection.dart';
import '../security/encrypted_storage_service.dart';
import '../../features/auth/presentation/bloc/auth_bloc.dart';
import 'api_endpoint_interceptor.dart';

class AuthInterceptor extends Interceptor {
  static const String tokenKey = 'admin_auth_token';
  static const String refreshTokenKey = 'admin_refresh_token';
  static const String deviceIdKey = 'admin_device_id';

  final EncryptedStorageService _storage;
  final Future<String?> Function(RequestOptions failedOptions)? onRefreshOverride;

  String? _cachedToken;
  String? _cachedRefreshToken;
  String? _cachedDeviceId;
  Completer<String?>? _refreshInFlight;
  Dio? _attachedClient;

  void attachClient(Dio client) {
    _attachedClient = client;
  }

  AuthInterceptor({
    String? initialToken,
    String? initialRefreshToken,
    EncryptedStorageService? storage,
    this.onRefreshOverride,
  })  : _cachedToken = initialToken,
        _cachedRefreshToken = initialRefreshToken,
        _storage = storage ?? EncryptedStorageService();

  @visibleForTesting
  static bool shouldAttachToken(RequestOptions options) {
    final path = options.path;
    if (!path.startsWith('http://') && !path.startsWith('https://')) {
      return true;
    }
    final target = Uri.tryParse(path);
    if (target == null || !target.hasAuthority) {
      return false;
    }
    if (isHospitalApi(target)) {
      return true;
    }
    if (options.baseUrl.isNotEmpty) {
      final base = Uri.tryParse(options.baseUrl);
      if (base != null && base.hasAuthority && base.origin == target.origin) {
        return true;
      }
    }
    if (Uri.base.hasAuthority &&
        (Uri.base.scheme == 'http' || Uri.base.scheme == 'https') &&
        Uri.base.origin == target.origin) {
      return true;
    }
    return false;
  }

  static bool _isAuthEndpoint(String path) =>
      path.contains('/api/v1/auth/login') ||
      path.contains('/api/v1/auth/refresh') ||
      path.contains('/api/v1/auth/logout');

  static String _generateUuidV4() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hexByte(int b) => b.toRadixString(16).padLeft(2, '0');
    final h = bytes.map(hexByte).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-'
        '${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  static String _formatBearer(String token) {
    final trimmed = token.trim();
    if (trimmed.toLowerCase().startsWith('bearer ')) return trimmed;
    return 'Bearer $trimmed';
  }

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (shouldAttachToken(options) && !_isAuthEndpoint(options.path)) {
      final token = await getToken();
      if (token != null && token.isNotEmpty) {
        options.headers['Authorization'] = _formatBearer(token);
      }
    }
    return handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final status = err.response?.statusCode;
    final req = err.requestOptions;
    final alreadyRetried = req.extra['_retried'] == true;

    if (status == 401 && !alreadyRetried && !_isAuthEndpoint(req.path)) {
      final nextToken = await _refreshSingleFlight(req);
      if (nextToken != null && nextToken.isNotEmpty) {
        try {
          req.extra['_retried'] = true;
          req.headers['Authorization'] = _formatBearer(nextToken);
          final shared = _attachedClient;
          if (shared != null) {
            final retried = await shared.fetch<dynamic>(req);
            return handler.resolve(retried);
          }
          final retryDio = Dio(
            BaseOptions(
              baseUrl: req.baseUrl,
              connectTimeout: req.connectTimeout ?? const Duration(seconds: 15),
              receiveTimeout: req.receiveTimeout ?? const Duration(seconds: 15),
              sendTimeout: req.sendTimeout ?? const Duration(seconds: 30),
            ),
          );
          try {
            final retried = await retryDio.fetch<dynamic>(req);
            return handler.resolve(retried);
          } finally {
            retryDio.close();
          }
        } catch (_) {
          // Fall through to logout on failed retry
        }
      }

      await clearTokens();
      try {
        if (getIt.isRegistered<AuthBloc>()) {
          getIt<AuthBloc>().add(AuthLogoutRequested());
        }
      } catch (_) {}
    }
    return handler.next(err);
  }

  Future<String?> _refreshSingleFlight(RequestOptions failedOptions) async {
    final existing = _refreshInFlight;
    if (existing != null) {
      return existing.future;
    }
    final completer = Completer<String?>();
    _refreshInFlight = completer;
    try {
      if (onRefreshOverride != null) {
        final token = await onRefreshOverride!(failedOptions);
        if (token != null && token.isNotEmpty) {
          await saveToken(token);
        }
        completer.complete(token);
        return token;
      }

      final refreshToken = await getRefreshToken();
      if (refreshToken == null || refreshToken.isEmpty) {
        completer.complete(null);
        return null;
      }
      final deviceId = await getOrCreateDeviceId();
      final refreshDio = Dio(
        BaseOptions(
          baseUrl: failedOptions.baseUrl,
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
          headers: const {'Content-Type': 'application/json'},
        ),
      );
      try {
        final resp = await refreshDio.post<Map<String, dynamic>>(
          '/api/v1/auth/refresh',
          data: {
            'refresh_token': refreshToken,
            'device_id': deviceId,
          },
        );
        final body = resp.data;
        final newAccess = body?['access_token']?.toString() ?? '';
        final newRefresh = body?['refresh_token']?.toString();
        if (newAccess.isNotEmpty) {
          await saveTokens(accessToken: newAccess, refreshToken: newRefresh);
          completer.complete(newAccess);
          return newAccess;
        }
      } finally {
        refreshDio.close();
      }
      completer.complete(null);
      return null;
    } catch (_) {
      completer.complete(null);
      return null;
    } finally {
      _refreshInFlight = null;
    }
  }

  Future<void> saveToken(String token) async {
    _cachedToken = token;
    try {
      await _storage.setString(tokenKey, token);
    } catch (_) {}
  }

  Future<void> saveTokens({
    required String accessToken,
    String? refreshToken,
  }) async {
    _cachedToken = accessToken;
    try {
      await _storage.setString(tokenKey, accessToken);
    } catch (_) {}
    if (refreshToken != null && refreshToken.isNotEmpty) {
      _cachedRefreshToken = refreshToken;
      try {
        await _storage.setString(refreshTokenKey, refreshToken);
      } catch (_) {}
    }
  }

  Future<String?> getToken() async {
    if (_cachedToken != null && _cachedToken!.isNotEmpty) {
      return _cachedToken;
    }
    try {
      _cachedToken = await _storage.getString(tokenKey);
      return _cachedToken;
    } catch (_) {
      return _cachedToken;
    }
  }

  Future<String?> getRefreshToken() async {
    if (_cachedRefreshToken != null && _cachedRefreshToken!.isNotEmpty) {
      return _cachedRefreshToken;
    }
    try {
      _cachedRefreshToken = await _storage.getString(refreshTokenKey);
      return _cachedRefreshToken;
    } catch (_) {
      return _cachedRefreshToken;
    }
  }

  Future<String> getOrCreateDeviceId() async {
    if (_cachedDeviceId != null && _cachedDeviceId!.isNotEmpty) {
      return _cachedDeviceId!;
    }
    try {
      final stored = await _storage.getString(deviceIdKey);
      if (stored != null && stored.isNotEmpty) {
        _cachedDeviceId = stored;
        return stored;
      }
    } catch (_) {}
    final generated = _generateUuidV4();
    _cachedDeviceId = generated;
    try {
      await _storage.setString(deviceIdKey, generated);
    } catch (_) {}
    return generated;
  }

  Future<void> clearToken() => clearTokens();

  Future<void> clearTokens() async {
    _cachedToken = null;
    _cachedRefreshToken = null;
    try {
      await _storage.remove(tokenKey);
      await _storage.remove(refreshTokenKey);
    } catch (_) {}
  }
}
