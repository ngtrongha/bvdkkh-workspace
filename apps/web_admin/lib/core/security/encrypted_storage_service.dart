import 'package:shared_preferences/shared_preferences.dart';
import 'app_crypto_service.dart';

/// Encrypted storage service for Web Admin.
/// Transparently encrypts all values with AES-256 / NaCl SecretBox
/// before persisting to local storage, preventing any plaintext exposure.
class EncryptedStorageService {
  final AppCryptoService _crypto;
  SharedPreferences? _prefs;

  EncryptedStorageService({AppCryptoService? crypto})
      : _crypto = crypto ?? AppCryptoService();

  Future<SharedPreferences> _getPrefs() async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  /// Encrypts and writes a string value to storage.
  Future<bool> setString(String key, String value) async {
    final prefs = await _getPrefs();
    final encrypted = _crypto.encryptString(value);
    return prefs.setString(key, encrypted);
  }

  /// Reads and decrypts a string value from storage.
  Future<String?> getString(String key) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(key);
    if (raw == null) return null;
    return _crypto.decryptString(raw);
  }

  /// Encrypts and writes a JSON object to storage.
  Future<bool> setJson(String key, Map<String, dynamic> jsonMap) async {
    final prefs = await _getPrefs();
    final encrypted = _crypto.encryptJson(jsonMap);
    return prefs.setString(key, encrypted);
  }

  /// Reads and decrypts a JSON object from storage.
  Future<Map<String, dynamic>?> getJson(String key) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(key);
    if (raw == null) return null;
    return _crypto.decryptJson(raw);
  }

  /// Removes a key from storage.
  Future<bool> remove(String key) async {
    final prefs = await _getPrefs();
    return prefs.remove(key);
  }

  /// Removes all keys matching [prefix] from storage.
  Future<void> removeByPrefix(String prefix) async {
    final prefs = await _getPrefs();
    final matching = prefs.getKeys().where((k) => k.startsWith(prefix)).toList();
    for (final key in matching) {
      await prefs.remove(key);
    }
  }

  /// Clears all storage entries.
  Future<bool> clear() async {
    final prefs = await _getPrefs();
    return prefs.clear();
  }

  /// Checks if a key exists in storage.
  Future<bool> containsKey(String key) async {
    final prefs = await _getPrefs();
    return prefs.containsKey(key);
  }
}
