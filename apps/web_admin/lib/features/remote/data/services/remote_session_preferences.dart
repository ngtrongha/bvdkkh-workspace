import 'package:shared_preferences/shared_preferences.dart';

class RemoteSessionPreferences {
  static const _prefix = 'remote_session.';
  static const optionKeys = {
    'image-quality',
    'custom-image-quality',
    'custom-fps',
    'adaptive-bitrate',
    'max-width',
    'video-codec',
    'show-remote-cursor',
    'disable-audio',
    'disable-clipboard',
  };
  static const _booleans = {
    'adaptive-bitrate',
    'show-remote-cursor',
    'disable-audio',
    'disable-clipboard',
    'virtual-cursor',
    'whiteboard',
    'performance-hud',
    'data-saver',
  };
  static const _choices = {
    'image-quality': ['best', 'balanced', 'low', 'saver', 'custom'],
    'video-codec': ['auto', 'h264', 'h265', 'vp9', 'av1'],
    'scale-mode': ['fit', 'original', 'stretch'],
    'input-mode': ['direct', 'trackpad'],
  };
  static const _ranges = {
    'custom-image-quality': (10, 100),
    'custom-fps': (5, 120),
    'max-width': (0, 3840),
  };
  static Future<void> _pendingWrites = Future.value();

  static Future<void> flush() => _pendingWrites;

  static bool _isValid(String key, Object? value) {
    if (_booleans.contains(key)) return value is bool;
    if (_choices.containsKey(key)) return _choices[key]!.contains(value);
    final range = _ranges[key];
    return range != null &&
        value is int &&
        value >= range.$1 &&
        value <= range.$2;
  }

  static Future<Map<String, dynamic>> load() async {
    await _pendingWrites;
    final prefs = await SharedPreferences.getInstance();
    // Reload so a new tab/session sees changes saved by another tab.
    await prefs.reload();
    final values = <String, dynamic>{};
    for (final key in {..._booleans, ..._choices.keys, ..._ranges.keys}) {
      final value = prefs.get('$_prefix$key');
      if (_isValid(key, value)) values[key] = value;
    }
    return values;
  }

  static Future<void> save(Map<String, dynamic> changes) {
    for (final entry in changes.entries) {
      if (!_isValid(entry.key, entry.value)) {
        throw ArgumentError.value(entry.value, entry.key, 'Invalid preference');
      }
    }
    final patch = Map<String, dynamic>.from(changes);
    final write = _pendingWrites.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      for (final entry in patch.entries) {
        final key = '$_prefix${entry.key}';
        final value = entry.value;
        final bool saved;
        if (value is bool) {
          saved = await prefs.setBool(key, value);
        } else if (value is int) {
          saved = await prefs.setInt(key, value);
        } else {
          saved = await prefs.setString(key, value as String);
        }
        if (!saved) {
          throw StateError('Could not save remote session preference');
        }
      }
    });
    _pendingWrites = write.catchError((Object _) {});
    return write;
  }
}
