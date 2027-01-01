import 'package:dio/dio.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/network/api_response.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../core/security/encrypted_storage_service.dart';
import '../../../remote/data/services/floating_session_manager.dart';
import '../../../support/presentation/support_ticket_manager.dart';
import '../models/login_model.dart';

const _webAdminAppVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '1.0.3',
);

class AuthRepository {
  final DioClient _client;

  AuthRepository(this._client);

  Future<void> exchangeClientTicket(String ticket) async {
    final exchange = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
    ));
    try {
      final response = await exchange.post<Map<String, dynamic>>(
        Uri.base.resolve('/admin/auth/client-ticket').toString(),
        data: {'ticket': ticket},
      );
      final token = response.data?['access_token'] ?? response.data?['token'];
      final refresh = response.data?['refresh_token'];
      if (token is String && token.isNotEmpty) {
        await _client.authInterceptor.saveTokens(
          accessToken: token,
          refreshToken: refresh is String ? refresh : null,
        );
      }
    } on DioException {
      // Expired or unavailable handoffs fall back to normal WebAdmin login.
    } finally {
      exchange.close();
    }
  }

  Future<LoginResult?> login({
    required String username,
    required String password,
    String? tfaCode,
    String? tfaTicket,
  }) async {
    final deviceId = await _client.authInterceptor.getOrCreateDeviceId();
    final payload = <String, dynamic>{
      'employee_code': username.trim().toUpperCase(),
      'password': password,
      'device': {
        'device_id': deviceId,
        'machine_name': 'BVDKKH Workspace WebAdmin',
        'os_platform': 'web',
        'app_version': _webAdminAppVersion,
      },
    };
    if (tfaCode != null && tfaCode.trim().isNotEmpty) {
      payload['totp_code'] = tfaCode.trim();
    }
    if (tfaTicket != null && tfaTicket.trim().isNotEmpty) {
      payload['tfaTicket'] = tfaTicket.trim();
    }

    final response = await _client.dio.post<Map<String, dynamic>>(
      '/api/v1/auth/login',
      data: payload,
    );
    final body = response.data ?? <String, dynamic>{};
    if (body['require_tfa'] == true || body['require_tfa_setup'] == true) {
      return LoginResult.fromJson(body);
    }
    if (body['access_token'] is String) {
      final result = LoginResult.fromWorkspaceAuthJson(body);
      if (result.token.isNotEmpty) {
        await _client.authInterceptor.saveTokens(
          accessToken: result.token,
          refreshToken: result.refreshToken,
        );
      }
      return result;
    }

    final apiResp = ApiResponse<LoginResult>.fromJson(
      body,
      (json) => LoginResult.fromJson(json as Map<String, dynamic>),
    );
    if (apiResp.isSuccess && apiResp.data != null) {
      if (apiResp.data!.token.isNotEmpty) {
        await _client.authInterceptor.saveTokens(
          accessToken: apiResp.data!.token,
          refreshToken: apiResp.data!.refreshToken,
        );
      }
      return apiResp.data;
    }
    throw Exception(
      apiResp.message.isNotEmpty ? apiResp.message : 'Đăng nhập thất bại',
    );
  }

  Future<LoginResult> confirmTfaEnrollment({
    required String tfaSetupTicket,
    required String tfaCode,
  }) async {
    final deviceId = await _client.authInterceptor.getOrCreateDeviceId();
    final response = await _client.dio.post<Map<String, dynamic>>(
      '/api/v1/auth/2fa/enroll-confirm',
      data: {
        'tfa_setup_ticket': tfaSetupTicket.trim(),
        'totp_code': tfaCode.trim(),
        'device': {
          'device_id': deviceId,
          'machine_name': 'BVDKKH Workspace WebAdmin',
          'os_platform': 'web',
          'app_version': _webAdminAppVersion,
        },
      },
    );
    final body = response.data ?? <String, dynamic>{};
    final result = LoginResult.fromWorkspaceAuthJson(body);
    if (result.token.isNotEmpty) {
      await _client.authInterceptor.saveTokens(
        accessToken: result.token,
        refreshToken: result.refreshToken,
      );
    }
    return result;
  }

  Future<UserInfo?> getUserInfo() async {
    try {
      final response = await _client.dio.get<Map<String, dynamic>>(
        '/api/v1/auth/me',
      );
      final body = response.data;
      if (body != null) {
        if (body.containsKey('employee_code') || body.containsKey('id')) {
          return UserInfo.fromJson(body);
        }
        final inner = body['data'];
        if (inner is Map<String, dynamic>) {
          return UserInfo.fromJson(inner);
        }
      }
    } catch (_) {
      // Fallback to /admin/userinfo compatibility endpoint
    }
    try {
      final response = await _client.dio.get<Map<String, dynamic>>(
        '/admin/userinfo',
      );
      final body = response.data;
      if (body == null) return null;
      final apiResp = ApiResponse<UserInfo>.fromJson(
        body,
        (json) => UserInfo.fromJson(json as Map<String, dynamic>),
      );
      return apiResp.data;
    } catch (_) {
      return null;
    }
  }

  Future<void> logout() async {
    try {
      final refresh = await _client.authInterceptor.getRefreshToken();
      final deviceId = await _client.authInterceptor.getOrCreateDeviceId();
      await _client.dio.post(
        '/api/v1/auth/logout',
        data: {
          if (refresh != null && refresh.isNotEmpty) 'refresh_token': refresh,
          'device_id': deviceId,
        },
      );
    } catch (_) {
      // Best-effort logout notification to backend
    } finally {
      await _client.authInterceptor.clearTokens();
      try {
        if (getIt.isRegistered<FloatingSessionManager>()) {
          getIt<FloatingSessionManager>().closeAllSessions();
        }
      } catch (_) {}
      try {
        if (getIt.isRegistered<SupportTicketManager>()) {
          getIt<SupportTicketManager>().stop();
        }
      } catch (_) {}
      try {
        if (getIt.isRegistered<EncryptedStorageService>()) {
          await getIt<EncryptedStorageService>()
              .removeByPrefix('remote_pwd_');
        }
      } catch (_) {}
    }
  }

  Future<bool> isAuthenticated() async {
    final token = await _client.authInterceptor.getToken();
    return token != null && token.isNotEmpty;
  }
}
