import 'dart:convert';
import 'package:crypto/crypto.dart' as crypto;
import 'package:pinenacl/api.dart';
// ignore: implementation_imports
import 'package:pinenacl/src/authenticated_encryption/secret.dart';
import 'package:pinenacl/tweetnacl.dart';

/// Core cryptographic service for BVDKKH-Remote WebAdmin.
/// Encrypts new vault secrets with `enc:v2:` while preserving read-only
/// decryption compatibility for legacy `enc:v1:` stored sessions.
class AppCryptoService {
  static const String _encryptionPrefix = 'enc:v2:';
  static const String _legacyEncryptionPrefix = 'enc:v1:';
  static const String _appSalt = 'bvdkkh_admin_secure_vault_v2_salt_2026';

  static const String _legacyV1SaltB64 =
      'cnVzdGRlc2tfYWRtaW5fc2VjdXJlX3ZhdWx0X3YxX3NhbHRfMjAyNg==';
  static const String _legacyV1PrefixB64 =
      'X19ydXN0ZGVza19tYXN0ZXJfa2V5X2Rlcml2YXRpb25fXzo=';

  late final Uint8List _masterKey;
  late final Uint8List _legacyV1Key;

  AppCryptoService([String? customSecret]) {
    final seed = customSecret ?? _appSalt;
    _masterKey = _deriveV2Key(seed);
    final legacySeed =
        customSecret ?? utf8.decode(base64Decode(_legacyV1SaltB64));
    _legacyV1Key = _deriveLegacyV1Key(legacySeed);
  }

  static Uint8List _deriveV2Key(String secret) {
    final bytes = utf8.encode('__bvdkkh_master_key_derivation__:$secret');
    final digest = crypto.sha256.convert(bytes);
    return Uint8List.fromList(digest.bytes);
  }

  static Uint8List _deriveLegacyV1Key(String secret) {
    final prefix = utf8.decode(base64Decode(_legacyV1PrefixB64));
    final bytes = utf8.encode('$prefix$secret');
    final digest = crypto.sha256.convert(bytes);
    return Uint8List.fromList(digest.bytes);
  }

  /// Checks if a string is encrypted with [AppCryptoService] (`enc:v2:` or `enc:v1:`).
  static bool isEncrypted(String? value) {
    if (value == null) return false;
    return value.startsWith(_encryptionPrefix) ||
        value.startsWith(_legacyEncryptionPrefix);
  }

  /// Encrypts a plaintext UTF-8 string into an `enc:v2:` base64 ciphertext.
  String encryptString(String plaintext) {
    if (plaintext.isEmpty) return plaintext;
    try {
      final plaintextBytes = utf8.encode(plaintext);
      final nonce = Uint8List.fromList(TweetNaCl.randombytes(24));
      final secretBox = SecretBox(_masterKey);
      final encrypted = secretBox.encrypt(plaintextBytes, nonce: nonce);

      final combined = BytesBuilder();
      combined.add(nonce);
      combined.add(encrypted.cipherText);

      final encoded = base64Encode(combined.toBytes());
      return '$_encryptionPrefix$encoded';
    } catch (_) {
      rethrow;
    }
  }

  /// Decrypts an `enc:v2:` or legacy `enc:v1:` string back to plaintext UTF-8.
  String decryptString(String ciphertext) {
    if (!isEncrypted(ciphertext)) return ciphertext;
    final bool isV2 = ciphertext.startsWith(_encryptionPrefix);
    final prefixLen =
        isV2 ? _encryptionPrefix.length : _legacyEncryptionPrefix.length;
    final key = isV2 ? _masterKey : _legacyV1Key;

    try {
      final rawBase64 = ciphertext.substring(prefixLen);
      final combined = base64Decode(rawBase64);
      if (combined.length < 24 + 16) {
        return ciphertext;
      }

      final nonce = combined.sublist(0, 24);
      final cipherBytes = combined.sublist(24);

      final secretBox = SecretBox(key);
      final encryptedMsg =
          EncryptedMessage(nonce: nonce, cipherText: cipherBytes);
      final decryptedBytes = secretBox.decrypt(encryptedMsg, nonce: nonce);

      return utf8.decode(decryptedBytes);
    } catch (_) {
      return ciphertext;
    }
  }

  String encryptJson(Map<String, dynamic> jsonMap) {
    final jsonStr = jsonEncode(jsonMap);
    return encryptString(jsonStr);
  }

  Map<String, dynamic>? decryptJson(String ciphertext) {
    try {
      final jsonStr = decryptString(ciphertext);
      return jsonDecode(jsonStr) as Map<String, dynamic>?;
    } catch (_) {
      return null;
    }
  }

  static String hashSha256(String input) {
    final digest = crypto.sha256.convert(utf8.encode(input));
    return digest.toString();
  }
}
