import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bvdkkh_workspace_admin/core/network/auth_interceptor.dart';
import 'package:bvdkkh_workspace_admin/core/security/encrypted_storage_service.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/models/login_model.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/bvdkkh_remote_connection.dart';

void main() {
  group('Security Phase 1 Tests', () {
    test('UserInfo.fromJson fails closed for isAdmin and isSuperAdmin', () {
      final minimal = UserInfo.fromJson({
        'userId': 1,
        'username': 'admin',
        'roles': ['admin'],
      });
      expect(minimal.isSuperAdmin, isFalse);
      expect(minimal.isAdmin, isFalse);

      final regularAdmin = UserInfo.fromJson({
        'userId': 2,
        'username': 'it_staff',
        'position_code': 'ADMIN_IT',
        'position_level': 10,
        'permissions': ['users:manage', 'devices:control'],
      });
      expect(regularAdmin.isAdmin, isTrue);
      expect(regularAdmin.isSuperAdmin, isFalse);

      final superAdmin = UserInfo.fromJson({
        'userId': 1,
        'username': 'root',
        'position_code': 'SUPER_ADMIN',
        'position_level': 0,
        'isSuperAdmin': true,
        'permissions': ['users:manage', 'users:manage_admin'],
      });
      expect(superAdmin.isSuperAdmin, isTrue);
      expect(superAdmin.isAdmin, isTrue);
    });

    test('AuthInterceptor.shouldAttachToken scopes Authorization header', () {
      expect(
        AuthInterceptor.shouldAttachToken(RequestOptions(path: '/admin/users')),
        isTrue,
      );
      expect(
        AuthInterceptor.shouldAttachToken(
          RequestOptions(path: 'https://172.16.3.28/admin/devices'),
        ),
        isTrue,
      );
      expect(
        AuthInterceptor.shouldAttachToken(
          RequestOptions(path: 'http://172.16.3.28:21114/admin/devices'),
        ),
        isFalse,
      );
      expect(
        AuthInterceptor.shouldAttachToken(
          RequestOptions(path: 'https://172.16.3.28/admin/users'),
        ),
        isTrue,
      );
      expect(
        AuthInterceptor.shouldAttachToken(
          RequestOptions(path: 'https://evil.example/steal'),
        ),
        isFalse,
      );
    });

    test('EncryptedStorageService.removeByPrefix removes matching keys only',
        () async {
      SharedPreferences.setMockInitialValues({});
      final storage = EncryptedStorageService();
      await storage.setString('remote_pwd_111', 'secret1');
      await storage.setString('remote_pwd_222', 'secret2');
      await storage.setString('theme_mode', 'dark');

      await storage.removeByPrefix('remote_pwd_');

      expect(await storage.containsKey('remote_pwd_111'), isFalse);
      expect(await storage.containsKey('remote_pwd_222'), isFalse);
      expect(await storage.containsKey('theme_mode'), isTrue);
      expect(await storage.getString('theme_mode'), 'dark');
    });

    test('BvdkkhRemoteConnection frame guards enforce E2EE', () {
      expect(
        BvdkkhRemoteConnection.shouldRejectUnencryptedFrame(
          hasCipher: true,
          isEncrypted: false,
          channel: BvdkkhChannel.video,
        ),
        isTrue,
      );
      expect(
        BvdkkhRemoteConnection.shouldRejectUnencryptedFrame(
          hasCipher: true,
          isEncrypted: false,
          channel: BvdkkhChannel.signaling,
        ),
        isFalse,
      );
      expect(
        BvdkkhRemoteConnection.shouldDropPreCipherFrame(
          hasCipher: false,
          isEncrypted: false,
          channel: BvdkkhChannel.video,
        ),
        isTrue,
      );
      expect(
        BvdkkhRemoteConnection.shouldDropPreCipherFrame(
          hasCipher: false,
          isEncrypted: false,
          channel: BvdkkhChannel.signaling,
        ),
        isFalse,
      );
    });
  });
}
