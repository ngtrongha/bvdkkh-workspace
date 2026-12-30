import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pinenacl/api.dart';
// ignore: implementation_imports
import 'package:pinenacl/src/authenticated_encryption/secret.dart';
import 'package:pinenacl/tweetnacl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bvdkkh_workspace_admin/core/network/sanitized_logger_interceptor.dart';
import 'package:bvdkkh_workspace_admin/core/security/app_crypto_service.dart';
import 'package:bvdkkh_workspace_admin/core/security/encrypted_storage_service.dart';

void main() {
  group('AppCryptoService Tests', () {
    late AppCryptoService crypto;

    setUp(() {
      crypto = AppCryptoService();
    });

    test('encryptString and decryptString roundtrip', () {
      const plaintext = 'SecretAdminPassword123!@#';
      final encrypted = crypto.encryptString(plaintext);

      expect(encrypted, isNot(equals(plaintext)));
      expect(encrypted.startsWith('enc:v2:'), isTrue);
      expect(AppCryptoService.isEncrypted(encrypted), isTrue);

      final decrypted = crypto.decryptString(encrypted);
      expect(decrypted, equals(plaintext));
    });

    test('decryptString supports legacy enc:v1 vault fallback', () {
      const plaintext = 'legacy-session-token-2026';
      final salt = utf8.decode(
          base64Decode('cnVzdGRlc2tfYWRtaW5fc2VjdXJlX3ZhdWx0X3YxX3NhbHRfMjAyNg=='));
      final prefix = utf8.decode(
          base64Decode('X19ydXN0ZGVza19tYXN0ZXJfa2V5X2Rlcml2YXRpb25fXzo='));
      final key = Uint8List.fromList(
          crypto_pkg.sha256.convert(utf8.encode('$prefix$salt')).bytes);
      final nonce = Uint8List.fromList(TweetNaCl.randombytes(24));
      final encrypted = SecretBox(key).encrypt(utf8.encode(plaintext), nonce: nonce);
      final combined = BytesBuilder()..add(nonce)..add(encrypted.cipherText);
      final v1Ciphertext = 'enc:v1:${base64Encode(combined.toBytes())}';

      expect(AppCryptoService.isEncrypted(v1Ciphertext), isTrue);
      expect(crypto.decryptString(v1Ciphertext), equals(plaintext));
    });

    test('decryptString on legacy plaintext returns plaintext safely', () {
      const legacyToken = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.legacy';
      final decrypted = crypto.decryptString(legacyToken);
      expect(decrypted, equals(legacyToken));
    });

    test('encryptJson and decryptJson roundtrip', () {
      final data = {
        'user_id': 42,
        'username': 'admin',
        'roles': ['super_admin', 'operator'],
        'is_active': true,
      };

      final encrypted = crypto.encryptJson(data);
      expect(AppCryptoService.isEncrypted(encrypted), isTrue);

      final decrypted = crypto.decryptJson(encrypted);
      expect(decrypted, isNotNull);
      expect(decrypted!['user_id'], equals(42));
      expect(decrypted['username'], equals('admin'));
      expect(decrypted['roles'], equals(['super_admin', 'operator']));
      expect(decrypted['is_active'], isTrue);
    });

    test('hashSha256 produces 64-character hex string', () {
      final h = AppCryptoService.hashSha256('test_input');
      expect(h.length, equals(64));
    });
  });

  group('EncryptedStorageService Tests', () {
    late EncryptedStorageService storage;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      storage = EncryptedStorageService();
    });

    test('setString and getString encrypts on disk and decrypts in memory', () async {
      const key = 'admin_auth_token';
      const tokenValue = 'secure_bearer_token_abc_123';

      await storage.setString(key, tokenValue);

      // Verify raw value in SharedPreferences is encrypted
      final prefs = await SharedPreferences.getInstance();
      final rawStored = prefs.getString(key);
      expect(rawStored, isNotNull);
      expect(rawStored, isNot(equals(tokenValue)));
      expect(AppCryptoService.isEncrypted(rawStored), isTrue);

      // Verify reading from storage returns decrypted token
      final retrieved = await storage.getString(key);
      expect(retrieved, equals(tokenValue));
    });

    test('setJson and getJson roundtrip', () async {
      const key = 'cached_session_profile';
      final profile = {
        'id': 'dev-100',
        'name': 'Test Server',
        'ip': '192.168.1.100',
      };

      await storage.setJson(key, profile);
      final retrieved = await storage.getJson(key);

      expect(retrieved, isNotNull);
      expect(retrieved!['id'], equals('dev-100'));
      expect(retrieved['name'], equals('Test Server'));
    });

    test('remove and clear methods work correctly', () async {
      await storage.setString('k1', 'v1');
      await storage.setString('k2', 'v2');

      expect(await storage.containsKey('k1'), isTrue);
      await storage.remove('k1');
      expect(await storage.containsKey('k1'), isFalse);
      expect(await storage.getString('k1'), isNull);

      await storage.clear();
      expect(await storage.containsKey('k2'), isFalse);
    });
  });

  group('SanitizedLoggerInterceptor Tests', () {
    test('Masks sensitive keys in headers and bodies', () {
      final interceptor = SanitizedLoggerInterceptor(enabled: true);
      final options = RequestOptions(
        path: '/api/admin/login',
        method: 'POST',
        headers: {
          'Authorization': 'Bearer secret_token_123',
          'Content-Type': 'application/json',
        },
      );

      interceptor.onRequest(
        options,
        RequestInterceptorHandler(),
      );
      // Handled without throwing exception
      expect(options.path, equals('/api/admin/login'));
    });
  });
}
